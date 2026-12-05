"""Bygger Borås i portalen med Borås Stads egna öppna adresser (CC0) och planerna ur NGP.

Steg 1 (hämtning): python3 scripts/kommun_boras.py hamta  -> /tmp/geo/boras/
                   python3 scripts/lansstyrelsen.py hamta -> /tmp/geo/lst/
Steg 2 (bygge):    python3 scripts/kommun_boras.py bygg [--ngp ngp-data/1490.geojson.gz]

Utöver adresserna hämtas Borås Stads kartlager ur samma ArcGIS-server (kartportalen.boras.se):
gällande planer med länk till plankartan (Planöversikt), pågående detaljplaner och planprogram
med länk till projektsidan, Borås bygger, fastighetsytor (CC0), förskolor, hållplatser,
och kulturhistoriskt utpekad bebyggelse. Lagren hämtas
hela med REST-tjänstens query (sidvis), aldrig per adress. Utom adresser och fastigheter
(CC0 i catalog.boras.se) anger staden ingen licens för lagren; de är publika tjänster.

Adresserna kommer från Borås Stads adress-API (kartportalen.boras.se, listat som öppna data
med CC0 i catalog.boras.se). Resten byggs som för andra NGP-kommuner av kommun_ngp.py.
Det här är en mellanlösning: när Lantmäteriets adresser finns byggs Borås om med
kommun_ngp.py --adresser belagenhetsadresser_kn1490.zip, så att alla kommuner har samma källa.
"""
import argparse, json, os, re, sys, urllib.parse, urllib.request

sys.path.insert(0, os.path.dirname(__file__))
import kommun_ngp as ngp

RAW = '/tmp/geo/boras/'
API = ('https://kartportalen.boras.se/server/rest/services/Adresser/FeatureServer/0/query'
       '?f=json&outFields=BELADRESS2,LMV_DELETED&where=1%3D1&outSR=3006&orderByFields=ADRESSPLATS_ID'
       '&resultRecordCount=10000&resultOffset=')
# "Gatunamn 12B Postort"; landsbygdsadresser har fler ord före numret ("Södra Fagerhult Håven 5 Viskafors")
ADR = re.compile(r'^(.*?)\s+(\d+\s?[A-Za-zÅÄÖåäö]?(?:-\d+)?)(?:\s+(\D.*))?$')


def tolka(t):
    m = ADR.match(t.strip())
    if not m:
        return t.strip(), '', 'Borås'
    return m.group(1), m.group(2).replace(' ', ''), (m.group(3) or 'Borås').strip()


def hamta():
    os.makedirs(RAW, exist_ok=True)
    feats, off = [], 0
    while True:
        d = json.load(urllib.request.urlopen(API + str(off), timeout=300))
        feats += d['features']
        off += len(d['features'])
        if not d['features'] or not d.get('exceededTransferLimit'):
            break
    sett, ut = set(), []
    for f in feats:
        a, g = f['attributes'], f.get('geometry')
        if a.get('LMV_DELETED') == 'J' or not g or not a.get('BELADRESS2'):
            continue
        gata, nr, po = tolka(a['BELADRESS2'])
        if (gata, nr, po) in sett:
            continue
        sett.add((gata, nr, po))
        ut.append([gata, nr, round(g['x']), round(g['y']), po])
    json.dump(ut, open(RAW + 'adresser.json', 'w', encoding='utf-8'), ensure_ascii=False)
    print(f'{len(feats)} adresspunkter, {len(ut)} unika adresser')
    hamta_lager()


REST = 'https://kartportalen.boras.se/server/rest/services/'
PORTAL = 'https://kartportalen.boras.se/portal/'
# namn -> (tjänst/lager, fält)
LAGER = {
    'planer': 'Planöversikt/FeatureServer/6',
    'tomtindelning': 'Planöversikt/FeatureServer/7',
    'pagaende': 'Detaljplaner_pågående/FeatureServer/5',
    'planprogram': 'Planprogram_pågående/FeatureServer/6',
    'bygger_ytor': 'Borås_bygger_ytor/FeatureServer/9',
    'bygger_punkter': 'Borås_bygger_punkter/FeatureServer/7',
    'bygger_linjer': 'Borås_bygger_linjer/FeatureServer/8',
    'fastigheter': 'Fastighetsytor_extern/FeatureServer/9',
    'forskolor': 'Förskolor/FeatureServer/10',
    'hallplatser': 'Hållplatsområde/FeatureServer/0',
    'kulturhistorisk': 'Kulturhistorisk_utpekad_bebyggelse_extern/FeatureServer/3',
}
# Buller (Vägbuller_ekvivalent_2019 m.fl.), översvämning (100_årsflöde, Beräknat_högsta_flöde) och
# riskavstånd till farligt gods finns som MapServer, men tjänsten lämnar inte ut geometrierna
# (returnGeometry ger null). De är alltså bara till för visning i stadens karta och hämtas inte.
PLANARKIV = 'https://www.boras.se/bobyggaochtrafik/byggprojektochsamhallsplanering/detaljplanering/gallandedetaljplaner.4.168a9a3c158fdc7204c27aac.html'
PLANSIDA = 'https://www.boras.se/bobyggaochtrafik/byggprojektochsamhallsplanering/detaljplanering/pagaendeplanarbete.4.3cc917c815870110c129cef7.html'


def _query(path):
    """Alla objekt i ett lager som GeoJSON i SWEREF 99 TM, sidvis."""
    ut, off = [], 0
    while True:
        q = urllib.parse.urlencode({'where': '1=1', 'outFields': '*', 'outSR': 3006, 'f': 'geojson',
                                    'resultOffset': off, 'resultRecordCount': 1000})
        d = json.load(urllib.request.urlopen(REST + urllib.parse.quote(path) + '/query?' + q, timeout=300))
        ut += d.get('features', [])
        off += len(d.get('features', []))
        if not d.get('features') or not (d.get('exceededTransferLimit') or d.get('properties', {}).get('exceededTransferLimit')):
            break
    return ut


def _dokument():
    """Titel och beskrivning för alla PDF-dokument i stadens kartportal (plankartor), per id."""
    ut, start = {}, 1
    while start > 0:
        q = urllib.parse.urlencode({'q': 'type:PDF', 'num': 100, 'start': start, 'f': 'json'})
        d = json.load(urllib.request.urlopen(PORTAL + 'sharing/rest/search?' + q, timeout=120))
        for r in d['results']:
            ut[r['id']] = {'title': r.get('title') or '', 'snippet': r.get('snippet') or ''}
        start = d.get('nextStart', -1)
    return ut


def hamta_lager():
    os.makedirs(RAW + 'lager', exist_ok=True)
    for namn, path in LAGER.items():
        f = _query(path)
        json.dump({'type': 'FeatureCollection', 'features': f}, open(RAW + f'lager/{namn}.geojson', 'w'), ensure_ascii=False)
        print(namn, len(f))
    json.dump(_dokument(), open(RAW + 'lager/dokument.json', 'w'), ensure_ascii=False)


def _las(namn):
    from shapely.geometry import shape
    ut = []
    for f in json.load(open(RAW + f'lager/{namn}.geojson', encoding='utf-8'))['features']:
        if not f.get('geometry'):
            continue
        g = shape(f['geometry'])
        if not g.is_valid:
            g = g.buffer(0)
        ut.append((f.get('properties') or {}, g))
    return ut


def _https(u):
    u = (u or '').strip()
    return 'https://' + u[7:] if u.startswith('http://') else (u if u.startswith('https://') else '')


def _doc_id(u):
    m = re.search(r'id=([0-9a-f]{32})', u or '')
    return m.group(1) if m else ''


def _nr(s):
    """Plannummer att jämföra: 'BN: 2023-1783' -> '2023-1783', '1490K-P1355' -> 'P1355'."""
    s = s or ''
    m = re.search(r'(\d{4}-\d+)', s) or re.search(r'(P\d+(?:\s*[IV]+)?)', s)
    return m.group(1).replace(' ', '') if m else ''


def extra():
    """Allt utöver adresserna och NGP, i formatet kommun_ngp.bygg tar emot."""
    import lansstyrelsen
    dok = _dokument_cache()
    TYP = {'1548': 'Områdesbestämmelse', '1554': 'Detaljplan ändring', '1555': 'Områdesbestämmelse ändring'}

    def plan_rad(p, typ_std):
        did = _doc_id(p.get('dokument_kartportalen'))
        d = dok.get(did, {})
        snip = d.get('snippet', '')
        # "Gällande detaljplan P1307, Tosseryd, del av ..." eller "Stadsplan, P745, del av Kinnarumma (...)"
        m = re.match(r'^(?:Gällande\s+)?([A-Za-zÅÄÖåäö ]+?),?\s+(P\d+[^,]*|[\w-]+),\s*(.*)$', snip)
        typ = TYP.get(str(p.get('objekttyp')), typ_std)
        namn = ''
        if m:
            t = m.group(1).strip().capitalize()
            if t in ('Detaljplan', 'Stadsplan', 'Byggnadsplan', 'Avstyckningsplan', 'Områdesbestämmelse', 'Tomtindelning') and typ == typ_std:
                typ = t
            namn = m.group(3).strip()
        elif snip and not re.fullmatch(r'[\w ]+,\s*P\d+\.?', snip):
            namn = snip
        url = PORTAL + f'sharing/rest/content/items/{did}/data' if did else ''
        bet = p.get('altakt') or p.get('aktbet') or ''
        return [bet, typ, namn, url, '', (p.get('lagakraft') or p.get('beslutsdatum') or '')[:10]]

    planer = []
    for p, g in _las('planer'):
        if str(p.get('objekttyp')) == '1556':  # upphävd plan
            continue
        planer.append((plan_rad(p, 'Detaljplan'), g, _nr(p.get('planbet') or p.get('altakt'))))
    for p, g in _las('tomtindelning'):
        planer.append((plan_rad(p, 'Tomtindelning'), g, ''))

    fast = [((p.get('rk_fastighet') or p.get('fastighetsbeteckning') or '').strip(), p.get('area'), g) for p, g in _las('fastigheter')]

    # Planer i området: pågående planer och planprogram med länk till projektsidan, och Borås bygger
    fram = []
    for namn, kind in (('pagaende', 'Detaljplan'), ('planprogram', 'Planprogram')):
        for p, g in _las(namn):
            lank = _https(p.get('link'))
            fram.append(({'n': (p.get('namn') or '').strip(), 'k': kind, 't': 'Pågående',
                          'b': '', 'a': '', 'r': (p.get('typ') or '') if p.get('typ') not in (None, kind) else '',
                          'lk': [['Planens sida på boras.se', lank]] if lank else [],
                          'nr': _nr(p.get('plannummer'))}, g))
    for namn in ('bygger_ytor', 'bygger_punkter', 'bygger_linjer'):
        for p, g in _las(namn):
            if (p.get('typ') or '').startswith('Arbeten som påverkar trafik'):
                continue  # tillfälliga vägarbeten
            lank = _https(p.get('lank'))
            st = ' '.join((p.get('status') or '').split())
            fram.append(({'n': (p.get('namn') or '').strip(), 'k': (p.get('typ') or 'Projekt').strip(), 't': st,
                          'b': '', 'a': '', 'r': ' '.join((p.get('beskrivning') or '').split()),
                          'lk': [['Projektets sida på boras.se', lank]] if lank else []}, g))

    pre = [[(p.get('namn') or '').strip(), round(g.x), round(g.y), '', '', '', '', _https(p.get('link'))]
           for p, g in _las('forskolor') if g.geom_type == 'Point']
    stops = [[(p.get('namn') or '').strip(), round(g.x), round(g.y), [], _https(p.get('avgangstavlan'))]
             for p, g in _las('hallplatser') if g.geom_type == 'Point']

    lager = [
        {'id': 'kulturhistorisk', 'grupp': 'Natur och kulturmiljö', 'titel': 'Kulturhistoriskt utpekad bebyggelse', 'radie': 0, 'satt': 'lista',
         'in': 'Adresspunkten ligger inom bebyggelse som Borås Stad har pekat ut som kulturhistoriskt värdefull: {n}.',
         'tom': 'Adresspunkten ligger inte inom bebyggelse som Borås Stad har pekat ut som kulturhistoriskt värdefull.',
         'not': 'Utpekad bebyggelse kan ha krav på varsamhet vid ombyggnad, till exempel av fasader, fönster och tak.',
         'kalla': 'Borås Stad, kulturhistoriskt utpekad bebyggelse',
         'o': [([' '.join(x for x in ((p.get('omrade') or '').strip(), (p.get('fastighet') or '').strip()) if x),
                 Txt_kort(p.get('beskrivning_miljo')), ''], g) for p, g in _las('kulturhistorisk')]},
    ]
    return {'planer': planer, 'fastigheter': fast, 'framtid': fram, 'pre': pre, 'stops': stops,
            'lager': lager, 'nationella': lansstyrelsen.nationella_lager}


def Txt_kort(s, n=220):
    s = ' '.join((s or '').split())
    return s if len(s) <= n else s[:n].rsplit(' ', 1)[0] + ' …'


def _dokument_cache():
    return json.load(open(RAW + 'lager/dokument.json', encoding='utf-8'))


KT = {
    'b-kallor': [
        ['Adresser', 'Borås Stad, adresser (öppna data, CC0)'],
        ['Fastigheter', 'Borås Stad, fastighetsytor (öppna data, CC0)'],
        ['Gällande detaljplaner', 'Borås Stad, planöversikt med plankartor i stadens kartportal'],
        ['Planbestämmelser', 'Lantmäteriet, Nationella geodataplattformen (NGP), inlämnade av Borås Stad (CC0)'],
        ['Planer i området', 'Borås Stad, pågående detaljplaner, planprogram och Borås bygger; Lantmäteriet, nya planer i NGP'],
        ['Kulturhistoriskt utpekad bebyggelse', 'Borås Stad, kulturhistoriskt utpekad bebyggelse'],
        ['Förorenad mark', 'Länsstyrelserna, EBH-stödet, potentiellt förorenade områden (CC0)'],
        ['Riksintresse kulturmiljö', 'Riksantikvarieämbetet och länsstyrelserna (CC0)'],
        ['Strandskydd', 'Länsstyrelsen i Västra Götalands län (CC0)'],
        ['Förskolor och hållplatser', 'Borås Stad, förskolor och hållplatsområden'],
        ['Skolor', 'Skolverkets skolenhetsregister, aktiva skolenheter'],
        ['Fastighetsavgift', 'Skatteverket, belopp och procent för inkomståret 2026'],
    ],
    'b-plan-src': 'Källa: Borås Stad, planöversikten med plankartor i stadens kartportal. Planbestämmelserna i text kommer från Lantmäteriets plattform (NGP) och finns bara för planer som staden har lämnat in där. Adresspunkten har jämförts med planernas gränser.',
    'b-miljo-lead': 'Mark, strandskydd och kulturmiljö vid adresspunkten, ur länsstyrelsernas och Borås Stads öppna data.',
    'b-fut-lead': 'Pågående detaljplaner och planprogram, nya planer och stadens byggprojekt inom 1,5 km från adressen.',
    'b-fut-note': '',
    'b-stops-src': 'Källa: Borås Stad, hållplatsområden med länk till Västtrafiks avgångstavla. Linjer och tidtabell finns hos Västtrafik.',
    'b-pre-src': 'Källa: Borås Stads karta över förskolor. Plats söks hos staden och styrs inte av avståndet.',
    'b-map-src': 'Adresspunkter ur Borås Stads adressregister. Streckade ytor är pågående och nya detaljplaner och stadens byggprojekt. Avstånd fågelvägen från adresspunkten.',
}


def bygg(ngpvag):
    ngp.bygg(argparse.Namespace(
        kod='1490', id='boras', namn='Borås', kommun='Borås Stad', karta='https://www.boras.se/', planarkiv=PLANARKIV,
        ngp=ngpvag, adresser=RAW + 'adresser.json', hamtad='2026-12-05', utan_skolor=False,
        adresskalla='Borås Stad, adresser (öppna data, CC0)', extra=extra(), kt=KT,
        har={'stops': 1}, ngpflagga=0, saknas='trafikbuller, luftkvalitet, skyfall, översvämning och markradon',
        plansida=PLANSIDA))

if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('steg', choices=['hamta', 'bygg'])
    ap.add_argument('--ngp', help='NGP-filen för 1490 från hamta_ngp.py')
    a = ap.parse_args()
    hamta() if a.steg == 'hamta' else bygg(a.ngp)
