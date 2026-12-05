"""Rikstäckande lager ur Länsstyrelsernas geodatakatalog, för alla kommuner.

Alla lager laddas ned som zip (Länsstyrelsernas ShapeExport, ingen nyckel) och räknas mot
adresspunkterna lokalt. Inget frågas per adress mot någon tjänst.

    python3 scripts/lansstyrelsen.py hamta     # laddar ned till /tmp/geo/lst/

Lager:
- Potentiellt förorenade områden (EBH-stödet), hela Sverige, CC0. Punkter med bransch,
  riskklass och status.
- Riksintresse för kulturmiljövården (3 kap. 6 § miljöbalken), hela Sverige, CC0.
- Strandskydd per län där länsstyrelsen publicerar ett gällande lager med öppen licens
  (i dag Västra Götaland, CC0). Fler län läggs till i STRANDSKYDD.

Katalogen: https://ext-geodatakatalog.lansstyrelsen.se/GeodataKatalogen/
Används av kommun_ngp.py (nationella_lager) när en kommun byggs.
"""
import glob, os, sqlite3, sys, urllib.request, zipfile

RAW = '/tmp/geo/lst/'
DL = 'https://ext-dokument.lansstyrelsen.se/gemensamt/geodata/ShapeExport/'
HAMTAD = '2026-12-05'
FILER = {
    'ebh': DL + 'ext_foms_val.EBH_VMS_VARIANTEN.zip',
    'ri_kultur': DL + 'RAA.RAA_RI_kulturmiljovard_MB3kap6.zip',
}
# länskod -> zip med gällande strandskydd (bara lager med öppen licens)
STRANDSKYDD = {
    '14': DL + 'Lsto.pg302_strandskydd.zip',  # Västra Götaland, CC0
}
LAN_NAMN = {'14': 'Västra Götalands län'}


def hamta():
    os.makedirs(RAW, exist_ok=True)
    alla = dict(FILER, **{f'strandskydd_{k}': v for k, v in STRANDSKYDD.items()})
    for namn, url in alla.items():
        zp = RAW + namn + '.zip'
        if not os.path.exists(zp):
            print('hämtar', url)
            urllib.request.urlretrieve(url, zp)
        with zipfile.ZipFile(zp) as z:
            z.extractall(RAW + namn)
    print('klart')


def _gpkg(namn):
    f = glob.glob(RAW + namn + '/*.gpkg')
    if not f:
        raise SystemExit(f'Saknar {namn}: kör python3 scripts/lansstyrelsen.py hamta')
    return f[0]


def _rader(namn, bbox):
    """(egenskaper, shapely-geometri) inom bbox (SWEREF 99 TM) ur första tabellen i GeoPackage-filen."""
    import shapely
    from shapely.geometry import box
    db = sqlite3.connect(_gpkg(namn))
    tab, kol, srs = db.execute("select c.table_name, g.column_name, g.srs_id from gpkg_contents c "
                               "join gpkg_geometry_columns g using(table_name)").fetchone()
    if srs != 3006:
        raise SystemExit(f'{namn}: väntade EPSG:3006, fick {srs}')
    cols = [r[1] for r in db.execute(f'pragma table_info("{tab}")')]
    ram = box(*bbox)
    for rad in db.execute(f'select * from "{tab}"'):
        p = dict(zip(cols, rad))
        b = p.pop(kol)
        if not b:
            continue
        env = {0: 0, 1: 32, 2: 48, 3: 48, 4: 64}[(b[3] >> 1) & 7]
        g = shapely.from_wkb(bytes(b[8 + env:]))
        if g is None or g.is_empty or not g.intersects(ram):
            continue
        if not g.is_valid:
            g = g.buffer(0)
        yield p, g
    db.close()


def _rensa(s):
    return ' '.join(str(s or '').split())


def nationella_lager(kod, bbox):
    """Lagerdefinitioner (samma format som kommun_ngp.py:s lager) för en kommun.
    bbox = (minx, miny, maxx, maxy) i SWEREF 99 TM, gärna med marginal."""
    lager = []

    # förorenade områden: punkter, visa de närmaste inom 200 m
    obj = []
    for p, g in _rader('ebh', bbox):
        bransch = _rensa(p.get('PrimarBransch')) or 'Bransch saknas'
        rk = _rensa(p.get('RiskKlass'))
        st = _rensa(p.get('Status'))
        detalj = ', '.join(x for x in (f'riskklass {rk} enligt länsstyrelsen' if rk else 'ej riskklassad',
                                         st.lower() if st else '') if x)
        obj.append(([bransch, detalj, ''], g))
    lager.append({
        'id': 'ebh', 'grupp': 'Vatten och mark', 'titel': 'Förorenad mark',
        'radie': 200, 'satt': 'lista',
        'in': 'Ett objekt i länsstyrelsernas register över potentiellt förorenade områden ligger vid adresspunkten: {n}.',
        'nara': '{n}, ungefär {d} bort',
        'nara_intro': 'Närmast i länsstyrelsernas register över potentiellt förorenade områden:',
        'tom': 'Inget objekt i länsstyrelsernas register över potentiellt förorenade områden inom 200 m från adresspunkten.',
        'not': 'Registret listar platser där det har funnits verksamhet som kan ha förorenat marken, till exempel bensinstationer, verkstäder och industrier. Att en plats finns med betyder inte att marken är förorenad. Riskklass 1 är högst och 4 lägst.',
        'kalla': f'Länsstyrelserna, EBH-stödet, potentiellt förorenade områden (CC0), hämtat {HAMTAD}',
        'o': obj})

    # riksintresse kulturmiljövård: ytor, bara om adressen ligger inom eller nära
    obj = []
    for p, g in _rader('ri_kultur', bbox):
        lank = _rensa(p.get('OBJEKTLANK'))
        obj.append(([_rensa(p.get('NAMN')) or 'Riksintresse', _rensa(p.get('BESKRIVNIN')), lank if lank.startswith('https://') else ''], g))
    lager.append({
        'id': 'ri_kultur', 'grupp': 'Natur och kulturmiljö', 'titel': 'Riksintresse för kulturmiljövården',
        'radie': 300, 'satt': 'lista',
        'in': 'Adresspunkten ligger inom riksintresset {n}.',
        'nara': '{n}, ungefär {d} bort',
        'nara_intro': 'Adresspunkten ligger utanför riksintressen för kulturmiljövården. Närmast:',
        'tom': 'Adresspunkten ligger inte inom eller nära något riksintresse för kulturmiljövården.',
        'not': 'Inom ett riksintresse ska kulturvärdena tas till vara vid bygglov och planläggning. Det kan påverka till exempel tillbyggnader, fasadändringar och nya hus.',
        'kalla': f'Riksantikvarieämbetet och länsstyrelserna, riksintressen för kulturmiljövården (CC0), hämtat {HAMTAD}',
        'o': obj})

    lan = kod[:2]
    if lan in STRANDSKYDD:
        obj = [(['strandskydd', '', ''], g) for p, g in _rader(f'strandskydd_{lan}', bbox)
               if str(p.get('KOMMUNKOD') or kod) == kod]
        lager.append({
            'id': 'strandskydd', 'grupp': 'Natur och kulturmiljö', 'titel': 'Strandskydd',
            'radie': 0, 'satt': 'inom',
            'in': 'Adresspunkten ligger inom område med strandskydd enligt länsstyrelsens karta.',
            'tom': 'Adresspunkten ligger inte inom område med strandskydd enligt länsstyrelsens karta.',
            'not': 'Inom strandskydd krävs dispens för att bygga nytt, till exempel en friggebod eller brygga. Inom en detaljplan kan strandskyddet vara upphävt, och kommunen kan svara på vad som gäller för fastigheten.',
            'kalla': f'Länsstyrelsen i {LAN_NAMN.get(lan, "länet")}, gällande strandskydd (CC0), hämtat {HAMTAD}',
            'o': obj})
    return lager


if __name__ == '__main__':
    if sys.argv[1:] == ['hamta']:
        hamta()
    else:
        print(__doc__)
