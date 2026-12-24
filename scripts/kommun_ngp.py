"""Bygger portalens datafiler för en kommun ur Lantmäteriets öppna data.

Planerna kommer ur NGP (hämtade med scripts/ngp/hamta_ngp.py) och adresserna
ur Lantmäteriets belägenhetsadresser (en zip med GeoPackage per kommun).
Skolor hämtas från Skolverkets skolenhetsregister.

Användning:
    python3 scripts/kommun_ngp.py --kod 0380 --id uppsala --namn Uppsala --kommun "Uppsala kommun" \\
        --karta https://www.uppsala.se/ \\
        --ngp ngp-data/0380.geojson.gz --adresser belagenhetsadresser_kn0380.zip
    python3 scripts/kommun_ngp.py --bara-index      # bygger bara om sökindexet

Adresskällan går att byta: --adresser tar antingen Lantmäteriets zip eller en JSON-fil
med rader [gata, nummer, x, y, postort] i SWEREF 99 TM, t.ex. från kommunens egna öppna
adresser (scripts/kommun_boras.py). Med --adresskalla anges källan som visas i portalen.
När Lantmäteriets adresser finns byggs kommunen om med zip-filen, så att alla kommuner har
samma adresskälla. Utan --ngp får kommunen inga planer (bara texten om att de saknas).

Skriver portal/k/<id>/, lägger in kommunen i portal/k/kommuner.json och bygger om
sökindexet portal/k/sok/. Portalen laddar en sådan kommun först när någon söker där. Koordinaterna är SWEREF 99 TM (EPSG:3006), som Lantmäteriet levererar.
Beroenden: numpy, shapely, pyproj.

NGP innehåller i första hand planer som påbörjats från 2022, så de flesta adresser
ligger i en äldre plan som inte finns här. Portalen säger det i stället för
"ingen detaljplan" (se ngp i KOM i portal/index.html).
"""
import argparse, collections, gzip, json, os, re, sqlite3, struct, tempfile, urllib.request, zipfile

PORTAL = os.path.join(os.path.dirname(__file__), '..', 'portal') + '/'
SKV = 'https://api.skolverket.se/skolenhetsregistret/v2/school-units'
PAGAENDE = {'påbörjad': 'Påbörjad', 'samråd': 'Samråd', 'granskning': 'Granskning', 'antagen': 'Antagen',
            'överklagad': 'Överklagad', 'tillsyn': 'Tillsyn'}
# NGP:s plantyper översatta till de typer portalen redan förklarar (PT i index.html)
PLANTYP = {'detaljplan': 'Detaljplan', 'stadsplan': 'Stadsplan', 'byggnadsplan': 'Byggnadsplan',
           'avstyckningsplan': 'Avstyckningsplan'}
NARA = 1500  # meter, samma radie som "Planerat i området" för Göteborg och Partille
NY = '2022-01-01'
KSTEG = 200000  # adressnumren för kommun <kod> börjar på kod * KSTEG (samma som KSTEG i index.html)
SAKNAS = 'trafikbuller, luftkvalitet, skyfall, översvämning, markradon och förorenad mark'


def datum(s):
    """NGP har enstaka felregistrerade datum (t.ex. år 0201). Visa bara rimliga."""
    return s if s and '1850-01-01' <= s <= '2100-01-01' else ''


def las_gpkg(zipvag):
    """Alla punkter i första punkttabellen i GeoPackage-filen i zip-arkivet: (egenskaper, x, y, srs)."""
    with tempfile.TemporaryDirectory() as tmp:
        with zipfile.ZipFile(zipvag) as z:
            namn = [n for n in z.namelist() if n.lower().endswith('.gpkg')]
            if not namn:
                raise SystemExit(f'Ingen .gpkg i {zipvag}: {z.namelist()}')
            z.extract(namn[0], tmp)
        db = sqlite3.connect(os.path.join(tmp, namn[0]))
        tab, kol, srs = db.execute("select c.table_name, g.column_name, g.srs_id from gpkg_contents c "
                                   "join gpkg_geometry_columns g using(table_name) where c.data_type='features'").fetchone()
        cols = [r[1] for r in db.execute(f'pragma table_info("{tab}")')]
        ut = []
        for rad in db.execute(f'select * from "{tab}"'):
            p = dict(zip(cols, rad))
            b = p.pop(kol)
            if not b:
                continue
            flags = b[3]
            env = {0: 0, 1: 32, 2: 48, 3: 48, 4: 64}[(flags >> 1) & 7]
            wkb = b[8 + env:]
            bo = '<' if wkb[0] == 1 else '>'
            typ = struct.unpack(bo + 'I', wkb[1:5])[0] % 1000
            if typ == 1:
                x, y = struct.unpack(bo + 'dd', wkb[5:21])
            elif typ == 4:  # multipunkt: första punkten
                x, y = struct.unpack(bo + 'dd', wkb[9 + 5:9 + 21])
            else:
                continue
            ut.append((p, x, y))
        db.close()
    return ut, srs, cols


def falt(p, *namn):
    lo = {k.lower(): v for k, v in p.items()}
    for n in namn:
        v = lo.get(n.lower())
        if v not in (None, ''):
            return str(v).strip()
    return ''


def adresser(vag):
    if vag.endswith('.json'):
        # [gata, nummer, x, y, postort] i EPSG:3006, redan fria från dubbletter
        return [tuple(x) for x in json.load(open(vag, encoding='utf-8'))]
    rader, srs, cols = las_gpkg(vag)
    if srs not in (3006, None):
        raise SystemExit(f'Väntade SWEREF 99 TM (3006), fick {srs}')
    ut = []
    for p, x, y in rader:
        gata = falt(p, 'adressomrade_faststalltnamn', 'adressomrade', 'gatunamn', 'faststalltnamn', 'adressomradesnamn')
        nr = falt(p, 'adressplatsnummer', 'nummer', 'adressnummer')
        bok = falt(p, 'bokstavstillagg', 'littera')
        po = falt(p, 'postort')
        status = falt(p, 'status', 'adressplatsstatus').lower()
        if not gata or status in ('avregistrerad', 'gällande ej', 'reserverad'):
            continue
        ut.append((gata, (nr + bok).strip(), round(x), round(y), po))
    if not ut:
        raise SystemExit(f'Hittade inga adresser. Kolumner i filen: {cols}')
    # samma adress kan finnas två gånger (t.ex. entréer); behåll den första. Samma gatunamn
    # i två orter är två gator.
    sett, unika = set(), []
    for a in ut:
        if (a[0], a[1], a[4]) not in sett:
            sett.add((a[0], a[1], a[4]))
            unika.append(a)
    return unika


def planer(ngpvag):
    from shapely.geometry import shape
    if not ngpvag:
        return {}, []
    with gzip.open(ngpvag, 'rt', encoding='utf-8') as f:
        feats = json.load(f)['features']
    plan, best = {}, []
    for f in feats:
        p = f['properties']
        typ = (p.get('feature') or {}).get('typ')
        dp = p.get('detaljplan') or {}
        if not f.get('geometry'):
            continue
        g = shape(f['geometry'])
        if not g.is_valid:
            g = g.buffer(0)
        if typ == 'detaljplan':
            plan[dp.get('objektidentitet') or f['id']] = (dp, g)
        elif g.geom_type in ('Polygon', 'MultiPolygon'):
            pb = p.get('planbestammelse') or {}
            # ofyllda platshållare i planen, t.ex. "[laga kraft:text]", visas som "[laga kraft]"
            text = re.sub(r'\[([^\]:]*):text\]', r'[\1]', (pb.get('bestammelseformulering') or '').strip())
            if text and dp.get('status') == 'laga kraft':
                best.append((dp.get('objektidentitet'), typ, pb.get('kategori') or '', text, g))
    return plan, best


def skolor(kod):
    from pyproj import Transformer
    T = Transformer.from_crs(4326, 3006, always_xy=True)
    d = json.load(urllib.request.urlopen(f'{SKV}?municipality_code={kod}', timeout=60))
    ut = []
    for u in d['data']['attributes']:
        if u['status'] != 'AKTIV':
            continue
        c = u['schoolUnitCode']
        a = json.load(urllib.request.urlopen(f'{SKV}/{c}', timeout=60))['data']['attributes']
        ad = [x for x in a.get('addresses', []) if x.get('type') == 'BESOKSADRESS' and x.get('geoCoordinates')]
        if not ad:
            continue
        g = ad[0]['geoCoordinates']
        x, y = T.transform(float(g['longitude']), float(g['latitude']))
        tp = a.get('schoolTypes') or []
        stp = a.get('schoolTypeProperties') or {}
        grades = (stp.get('gr') or stp.get('grs') or {}).get('grades') or []
        kind = 'gy' if ('GY' in tp or 'GYS' in tp) and 'GR' not in tp and 'GRS' not in tp else ('gr' if ('GR' in tp or 'GRS' in tp or 'FKLASS' in tp) else 'ovr')
        if kind == 'ovr':
            continue
        ut.append([a.get('displayName') or a.get('schoolName'), round(x), round(y), kind,
                   (('F–' + grades[-1]) if 'FKLASS' in tp and grades else (grades[0] + '–' + grades[-1] if grades else '')),
                   ad[0].get('streetAddress', ''), c, 1 if 'GRS' in tp or 'GYS' in tp else 0])
    return ut


def lager_traffar(lager, pts):
    """{adress: [lager, objekt, meter, ...]} för objekten inom varje lagers radie,
    högst åtta per lager och adress, närmast först."""
    import shapely
    lhits = collections.defaultdict(list)
    for li, L in enumerate(lager):
        obj = L['o']
        if not obj:
            continue
        tree = shapely.STRtree([g for _, g in obj])
        r = L.get('radie', 0)
        q = shapely.buffer(pts, r) if r else pts
        ai, gi = tree.query(q, predicate='intersects')
        for i, j in zip(ai, gi):
            m = round(obj[int(j)][1].distance(pts[int(i)]))
            lhits[int(i)].append((li, int(j), m))
    for i, h in lhits.items():
        h.sort(key=lambda t: (t[0], t[2]))
        flat, per = [], collections.Counter()
        for t in h:
            per[t[0]] += 1
            if per[t[0]] <= 8:
                flat += list(t)
        lhits[i] = flat
    return lhits


def skriv_lager(ut, lager):
    if lager:
        json.dump({'l': [{k: v for k, v in L.items() if k != 'o'} | {'o': [o for o, _ in L['o']]} for L in lager]},
                  open(ut + 'lager.json', 'w'), ensure_ascii=False, separators=(',', ':'))
        for L in lager:
            print(f"  lager {L['id']}: {len(L['o'])} objekt")
    elif os.path.exists(ut + 'lager.json'):
        os.remove(ut + 'lager.json')


def bygg(a):
    import numpy as np, shapely
    from shapely.geometry import mapping
    ut = os.path.join(PORTAL, 'k', a.id) + '/'
    os.makedirs(ut + 'm', exist_ok=True)

    adr = adresser(a.adresser)
    pts = shapely.points(np.array([[x[2], x[3]] for x in adr], dtype=float))
    plan, best = planer(a.ngp)
    ex = getattr(a, 'extra', None) or {}

    # gällande planer: vilka adresspunkter ligger i dem. Har kommunen ett eget, komplett
    # planregister (extra['planer']) används det i stället för NGP, som mest har nya planer.
    if ex.get('planer'):
        gall = [(nr, rec, g) for rec, g, nr in ex['planer']]
    else:
        gall = [(k, dp, g) for k, (dp, g) in plan.items() if dp.get('status') == 'laga kraft']
    cov = collections.defaultdict(set)
    if gall:
        ai, gi = shapely.STRtree([g for _, _, g in gall]).query(pts, predicate='intersects')
        for i, j in zip(ai, gi):
            cov[int(i)].add(int(j))
    used = sorted({j for v in cov.values() for j in v})
    remap = {j: n for n, j in enumerate(used)}
    ptab = []
    ngp_namn = {}
    for dp, _ in plan.values():
        m = re.search(r'P\d+', dp.get('beteckning') or '')
        if m and (dp.get('namn') or '').strip():
            ngp_namn[m.group(0)] = re.sub(r'^Detaljplan för\s+', '', dp['namn'].strip())
    for j in used:
        _, dp, _ = gall[j]
        if ex.get('planer'):
            # redan [beteckning, typ, namn, plankarta, planbeskrivning, laga kraft]; namnet ur NGP om det saknas
            rec = list(dp)
            if not rec[2] and gall[j][0] in ngp_namn:
                rec[2] = ngp_namn[gall[j][0]]
            ptab.append(rec)
            continue
        # [beteckning, typ, namn, plankarta, planbeskrivning, laga kraft]. Dokumenten i NGP kräver
        # inloggning, så portalen länkar inte till dem.
        ptab.append([dp.get('beteckning') or '', PLANTYP.get(dp.get('typ'), 'Detaljplan'), (dp.get('namn') or '').strip(),
                     '', '', datum(dp.get('datumLagakraft'))])
    # kommunens plankarta per plannummer, för att länka NGP:s nya planer
    plankarta = {nr: rec[3] for rec, g, nr in ex.get('planer', []) if nr and rec[3]}

    # planbestämmelser som täcker adresspunkten, med unika texter
    btxt, bidx, bcov = [], {}, collections.defaultdict(list)
    if best:
        ai, gi = shapely.STRtree([b[4] for b in best]).query(pts, predicate='intersects')
        for i, j in zip(ai, gi):
            _, typ, kat, text, _ = best[int(j)]
            key = (kat, text)
            if key not in bidx:
                bidx[key] = len(btxt)
                btxt.append([kat, text, 1 if typ == 'användningsbestämmelse' else 0])
            if bidx[key] not in bcov[int(i)]:
                bcov[int(i)].append(bidx[key])

    # pågående planer och nya planer (från 2022) -> framtid.json, "Planerat i området"
    fut, fgeo = [], []
    def geo(g):
        return json.loads(json.dumps(mapping(g.simplify(2)), default=list), parse_float=lambda s: round(float(s)))
    # kommunens egna pågående planer och projekt, med länk till sidan om just den planen
    egna = ex.get('framtid', [])
    egna_nr = {f.get('nr'): f for f, _ in egna if f.get('nr')}
    for k, (dp, g) in plan.items():
        st = dp.get('status')
        lk = datum(dp.get('datumLagakraft'))
        nr = re.search(r'(\d{4}-\d+)|(P\d+)', dp.get('beteckning') or '')
        nr = nr.group(0) if nr else ''
        if st in PAGAENDE:
            if nr in egna_nr:
                continue  # samma plan finns i kommunens lista, med länk
            t, b = PAGAENDE[st], ('Påbörjad ' + datum(dp.get('datumPaborjat'))) if datum(dp.get('datumPaborjat')) else ''
        elif st == 'laga kraft' and lk >= NY:
            t, b = 'Laga kraft ' + lk, ''
            if nr in egna_nr:
                egna_nr[nr]['t'] = t  # kommunens lista har inte hunnit ta bort planen
                continue
        else:
            continue
        lank = [['Plankartan hos kommunen', plankarta[nr]]] if nr in plankarta else []
        fut.append({'n': (dp.get('namn') or dp.get('beteckning') or 'Detaljplan').strip(), 'k': 'Detaljplan',
                    't': t, 'b': b, 'a': '', 'lk': lank, 'g': geo(g)})
        fgeo.append(g)
    for f, g in egna:
        fut.append({**{k: v for k, v in f.items() if k != 'nr'}, 'g': geo(g)})
        fgeo.append(g)
    ftree = shapely.STRtree(fgeo) if fgeo else None

    # fastighet och area där adresspunkten ligger
    fastighet = {}
    if ex.get('fastigheter'):
        fl = ex['fastigheter']
        ai, gi = shapely.STRtree([g for _, _, g in fl]).query(pts, predicate='intersects')
        for i, j in zip(ai, gi):
            bet, area, g = fl[int(j)]
            if int(i) not in fastighet or (area or 0) < (fastighet[int(i)][1] or 1e18):
                fastighet[int(i)] = (bet, round(area if area else g.area))

    # lager (buller, översvämning, förorenad mark, kulturmiljö ...): för varje adress de objekt
    # som ligger inom lagrets radie, som [lager, objekt, meter]
    lager = list(ex.get('lager', []))
    if ex.get('nationella'):
        xs, ys = [x[2] for x in adr], [x[3] for x in adr]
        lager += ex['nationella'](a.kod, (min(xs) - 2000, min(ys) - 2000, max(xs) + 2000, max(ys) + 2000))
    lhits = lager_traffar(lager, pts)
    skriv_lager(ut, lager)

    E0, N0 = min(x[2] for x in adr), min(x[3] for x in adr)
    streets = collections.OrderedDict()
    order = sorted(enumerate(adr), key=lambda t: (t[1][0].lower(), int(re.match(r'\d*', t[1][1]).group() or 0), t[1][1]))
    for i, x in order:
        # en gata per namn och postort, så att samma gatunamn i två orter blir två gator
        streets.setdefault((x[0], x[4]), []).append((i, [x[1], x[2] - E0, x[3] - N0] + sorted(remap[j] for j in cov.get(i, []))))
    seq = [i for rows in streets.values() for i, _ in rows]
    s_out = []
    for (name, po), rows in streets.items():
        s_out.append([name, [r for _, r in rows], po])
    json.dump({'o': [E0, N0], 's': s_out}, open(ut + 'adresser.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    json.dump({'pfx': '', 'p': ptab, 'b': btxt}, open(ut + 'planer.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    json.dump({'src': f'Lantmäteriet, detaljplaner i Nationella geodataplattformen (NGP), kommunkod {a.kod}, hämtade {a.hamtad}',
               'url': '', 'f': fut}, open(ut + 'framtid.json', 'w'), ensure_ascii=False, separators=(',', ':'))

    rows = []
    for i in seq:
        fids = []
        if ftree is not None:
            for j in ftree.query(pts[i].buffer(NARA), predicate='intersects'):
                fids += [int(j), round(fgeo[int(j)].distance(pts[i]))]
        # samma kolumner som Göteborg och Partille; det som saknas är -1 eller null.
        # Kolumn 17 är planbestämmelser som täcker punkten (index i planer.json "b").
        # Kolumn 18 är träffar i lager.json: [lager, objekt, meter, lager, objekt, meter, ...].
        fa = fastighet.get(i, (None, None))
        rows.append([-1, -1, None, None, -1, None, None, None, None, None, None, fids,
                     fa[0], fa[1], -1, -1, None, bcov.get(i, []), lhits.get(i, [])])
    B = 5000
    for f in os.listdir(ut + 'm'):
        os.remove(ut + 'm/' + f)
    for s in range(0, len(rows), B):
        json.dump(rows[s:s + B], open(f'{ut}m/{s // B}.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    gm = json.load(open(PORTAL + 'miljo-meta.json'))
    meta = {k: gm[k] for k in ('leqb', 'maxb', 'radon')}
    meta.update({'cols': gm['cols'] + ['geoteknik', 'bestammelser', 'lager'], 'block': B})
    json.dump(meta, open(ut + 'miljo-meta.json', 'w'), ensure_ascii=False)

    if len(adr) >= KSTEG:
        raise SystemExit(f'{len(adr)} adresser får inte plats före nästa kommuns nummer ({KSTEG})')
    sk = [] if a.utan_skolor else skolor(a.kod)
    json.dump({'stops': ex.get('stops', []), 'schools': sk, 'pre': ex.get('pre', []), 'shops': [], 'pharm': []},
              open(ut + 'service.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    print(f'{a.id}: {len(adr)} adresser, {len(cov)} i en gällande plan, {len(ptab)} planer, '
          f'{len(btxt)} bestämmelser, {len(fut)} nya eller pågående planer, {len(sk)} skolor')

    post = {'id': a.id, 'namn': a.namn, 'kommun': a.kommun, 'kod': a.kod,
            'hamtad': a.hamtad, 'karta': a.karta, 'saknas': SAKNAS}
    if a.adresskalla:
        post['org'] = a.kommun  # "Borås Stads adressregister"
        # samma källförteckning som för NGP-kommuner, men med kommunens egna adresser
        post['kt'] = {'b-kallor': [['Adresser', a.adresskalla],
                                   ['Detaljplaner och planbestämmelser', f'Lantmäteriet, Nationella geodataplattformen (NGP), inlämnade av {a.kommun} (CC0)'],
                                   ['Skolor', 'Skolverkets skolenhetsregister, aktiva skolenheter'],
                                   ['Planerat i området', 'Lantmäteriet, nya och pågående detaljplaner i NGP'],
                                   ['Fastighetsavgift', 'Skatteverket, belopp och procent för inkomståret 2026']],
                      'b-map-src': f'Adresspunkter ur {a.adresskalla.split(",")[0]}s adressregister. Streckade ytor är nya och pågående detaljplaner i Lantmäteriets underlag. Avstånd fågelvägen från adresspunkten. Håll muspekaren över en punkt för namnet.'}
    if getattr(a, 'kt', None):
        post['kt'] = a.kt
    if getattr(a, 'har', None):
        post['har'] = a.har
    if getattr(a, 'ngpflagga', None) is not None:
        post['ngp'] = a.ngpflagga
    if getattr(a, 'saknas', None):
        post['saknas'] = a.saknas
    if getattr(a, 'plansida', None):
        post['plansida'] = a.plansida  # kommunens lista över pågående planarbete
    if getattr(a, 'planarkiv', None):
        post['planarkiv'] = a.planarkiv  # kommunens sida om gällande detaljplaner
    registrera(post)
    sokindex()


def ruta(kid):
    """[minst x, minst y, störst x, störst y] för kommunens adresser (SWEREF 99 TM). Appen använder den
    för att veta vilken kommun en position ligger i innan adresserna har laddats."""
    a = json.load(open(f'{PORTAL}k/{kid}/adresser.json', encoding='utf-8'))
    e, n = a['o']
    r = [x for s in a['s'] for x in s[1]]
    return [e + min(x[1] for x in r), n + min(x[2] for x in r), e + max(x[1] for x in r), n + max(x[2] for x in r)]


def registrera(post):
    """Lägger in eller ersätter kommunen i portal/k/kommuner.json. Adressnumren börjar på kod * KSTEG."""
    lista = PORTAL + 'k/kommuner.json'
    alla = [k for k in (json.load(open(lista, encoding='utf-8')) if os.path.exists(lista) else []) if k['id'] != post['id']]
    alla.append({**post, 'b': int(post['kod']) * KSTEG, 'ruta': ruta(post['id'])})
    json.dump(sorted(alla, key=lambda k: k['kod']), open(lista, 'w', encoding='utf-8'), ensure_ascii=False, indent=1)


def gpkg_rader(vag, tabell=None):
    """(egenskaper, shapely-geometri, srs) för varje rad i en GeoPackage-tabell."""
    import shapely
    db = sqlite3.connect(vag)
    q = "select c.table_name, g.column_name, g.srs_id from gpkg_contents c join gpkg_geometry_columns g using(table_name)"
    tab, kol, srs = [r for r in db.execute(q) if tabell in (None, r[0])][0]
    cols = [r[1] for r in db.execute(f'pragma table_info("{tab}")')]
    for rad in db.execute(f'select * from "{tab}"'):
        p = dict(zip(cols, rad))
        b = p.pop(kol)
        if not b:
            continue
        env = {0: 0, 1: 32, 2: 48, 3: 48, 4: 64}[(b[3] >> 1) & 7]
        yield p, shapely.from_wkb(bytes(b[8 + env:])), srs
    db.close()


def fold(t):
    """Samma som fold() i index.html."""
    t = str(t).lower()
    for a, b in (('å', 'a'), ('ä', 'a'), ('à', 'a'), ('ö', 'o'), ('é', 'e'), ('è', 'e'), ('ü', 'u')):
        t = t.replace(a, b)
    return re.sub(r'\s+', ' ', re.sub(r'[^a-z0-9 ]+', ' ', t)).strip()


def sokindex():
    """Gatunamn i alla kommuner i kommuner.json, uppdelade på de två första bokstäverna i varje ord."""
    lista = PORTAL + 'k/kommuner.json'
    if not os.path.exists(lista):
        return
    sh = collections.defaultdict(list)
    for k in json.load(open(lista, encoding='utf-8')):
        d = json.load(open(PORTAL + f"k/{k['id']}/adresser.json", encoding='utf-8'))
        for name, rows, po in d['s']:
            for key in {w[:2] for w in fold(name).split(' ') if len(w) >= 2}:
                sh[key].append([name, k['id'], po, len(rows)])
    ut = PORTAL + 'k/sok/'
    os.makedirs(ut, exist_ok=True)
    for f in os.listdir(ut):
        os.remove(ut + f)
    for key, rows in sh.items():
        json.dump(rows, open(f'{ut}{key}.json', 'w', encoding='utf-8'), ensure_ascii=False, separators=(',', ':'))
    print('sökindex', len(sh), 'filer')


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--kod')
    ap.add_argument('--id', help='mappnamn under portal/k/, t.ex. uppsala')
    ap.add_argument('--namn', help='kort namn i portalen, t.ex. Uppsala')
    ap.add_argument('--kommun', help='t.ex. Uppsala kommun')
    ap.add_argument('--karta', help='kommunens webbplats', default='')
    ap.add_argument('--ngp')
    ap.add_argument('--adresser', help="Lantmäteriets zip eller en JSON-fil med [gata, nummer, x, y, postort]")
    ap.add_argument('--adresskalla', help='källan för adresserna om de inte kommer från Lantmäteriet')
    ap.add_argument('--hamtad', default='2026-11-28')
    ap.add_argument('--utan-skolor', action='store_true')
    ap.add_argument('--bara-index', action='store_true')
    a = ap.parse_args()
    if a.bara_index:
        sokindex()
    else:
        for x in ('kod', 'id', 'namn', 'kommun', 'adresser'):
            if not getattr(a, x):
                ap.error(f'--{x} behövs')
        bygg(a)
