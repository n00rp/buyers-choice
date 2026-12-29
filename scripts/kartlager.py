"""Ytor, linjer och punkter till kartan i appen: buller, översvämning, skyfall, förorenad mark med mera.

    python3 scripts/lansstyrelsen.py hamta    # Länsstyrelsernas lager till /tmp/geo/lst/
    python3 scripts/kartlager.py hamta        # Göteborgs lager till /tmp/geo/karta/
    python3 scripts/kartlager.py bygg         # alla kommuner till portal/karta/
    python3 scripts/kartlager.py bygg gavle   # bara en kommun

Kartan är delad i rutor på 2,5 km i kommunens koordinatsystem. Varje fil innehåller allt inom rutan och
1,2 km utanför, så att appen bara behöver hämta en fil per adress och ingen yta delas mitt i kartan.
Formerna förenklas till några meter. Avstånden i rapporten räknas inte härifrån, utan ur m/*.json.

portal/karta/lager.json: titel, text och källa per lager, och vilka lager varje kommun har.
portal/karta/<kommun>/<kolumn>_<rad>.json: {"o": [e0, n0], "l": {lager: [[namn, detalj, länk, former], …]}}
där en form är [typ, ring, hål, …], typ 0 punkt, 1 linje, 2 yta och en ring [x1, y1, x2, y2, …] i meter från o.
"""
import json, math, multiprocessing, os, shutil, sys, urllib.request
from concurrent.futures import ThreadPoolExecutor

RAW = '/tmp/geo/karta/'
ROT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORTAL = os.path.join(ROT, 'portal') + '/'
RUTA, KANT = 2500, 1200
HAMTAD = '2026-12-29'

# id -> (mapp i portal/, kommunkod, koordinatsystem)
KOMMUNER = {
    'goteborg': ('', '1480', 3007),
    'partille': ('k/partille/', '1402', 3007),
    'boras': ('k/boras/', '1490', 3006),
    'gavle': ('k/gavle/', '2180', 3006),
    'helsingborg': ('k/helsingborg/', '1283', 3006),
}

OP = 'https://services.sbk.goteborg.se/oversiktsplan-v4/wfs'
MILJO = 'https://geoserverextern.miljoforvaltningen.goteborg.se/geoserver/ows'
WFS = {
    'oversvamning': (OP, 'oversiktsplan-v4:op_risk_oversvamning_hoga_vattenstand_hansyn'),
    'skyfall': (OP, 'oversiktsplan-v4:op_skyfall_hansyn'),
    'buller': (MILJO, 'miljoovervakning_buller_v1:interna_berakningar_trafikbuller_2023_LAeq_v1'),
}
SIDA = 2500

LAGER = {
    'oversvamning': ('Översvämning', 'Område med risk för översvämning och höga vattenstånd enligt översiktsplanen.',
                     f'Göteborgs Stad, översiktsplanen, hämtat {HAMTAD}'),
    'skyfall': ('Skyfallsleder', 'Stråk där vatten rinner eller samlas vid skyfall, enligt översiktsplanen.',
                f'Göteborgs Stad, översiktsplanen, hämtat {HAMTAD}'),
    'buller': ('Trafikbuller', 'Beräknad ljudnivå från trafiken 2023, som medelvärde över dygnet. Kartan visar områden från 55 dBA.',
               f'Göteborgs Stad, miljöförvaltningen, hämtat {HAMTAD}'),
    'ebh': ('Förorenad mark', 'Platser i länsstyrelsernas register över potentiellt förorenade områden. Att en plats finns med betyder inte att marken är förorenad.',
            'Länsstyrelserna, EBH-stödet (CC0)'),
    'strandskydd': ('Strandskydd', 'Inom strandskydd krävs dispens för att bygga nytt. Inom en detaljplan kan strandskyddet vara upphävt.',
                    'Länsstyrelsen i Västra Götalands län (CC0)'),
    'ri_kultur': ('Riksintresse kulturmiljö', 'Kulturvärdena ska tas till vara vid bygglov och planläggning.',
                  'Riksantikvarieämbetet och länsstyrelserna (CC0)'),
}


def _las(url):
    import ssl
    # Stadens server för översiktsplanen klarar bara TLS 1.2.
    ctx = ssl.create_default_context()
    if url.startswith(OP):
        ctx.maximum_version = ssl.TLSVersion.TLSv1_2
    for forsok in range(3):
        try:
            with urllib.request.urlopen(url, timeout=120, context=ctx) as r:
                return json.load(r)
        except OSError:
            if forsok == 2:
                raise


def hamta():
    os.makedirs(RAW, exist_ok=True)
    for lid, (bas, typ) in WFS.items():
        def sida(i):
            return _las(f'{bas}?service=WFS&version=2.0.0&request=GetFeature&typeNames={typ}&outputFormat=application/json'
                        f'&srsName=EPSG:3007&sortBy={"min" if lid == "buller" else "status"}&count={SIDA}&startIndex={i * SIDA}')
        forsta = sida(0)
        n = forsta['numberMatched']
        with ThreadPoolExecutor(4) as p:
            alla = [forsta] + list(p.map(sida, range(1, math.ceil(n / SIDA))))
        f = {x['id']: x for s in alla for x in s['features'] if x.get('geometry')}
        print(lid, n, 'objekt,', len(f), 'med geometri')
        json.dump(list(f.values()), open(f'{RAW}{lid}.json', 'w'))


def _delar(g):
    """Enkla geometrier ur en samling."""
    return [d for x in g.geoms for d in _delar(x)] if hasattr(g, 'geoms') else [] if g.is_empty else [g]


def goteborg():
    """Stadens egna lager som {lager: [(namn, detalj, länk, geometri)]}."""
    import shapely
    from shapely.geometry import shape

    def las(lid):
        for x in json.load(open(f'{RAW}{lid}.json')):
            g = shape(x['geometry'])
            yield x['properties'], g if g.is_valid else g.buffer(0)

    ut = {'oversvamning': [('', '', '', shapely.union_all([g for _, g in las('oversvamning')]).simplify(3))]}
    sky = [g for _, g in las('skyfall')]
    ut['skyfall'] = [('', '', '', g.simplify(3)) for g in sky]
    # Bullret läggs ihop ruta för ruta i bullerytor(), annars blir formerna för stora.
    ut['buller'] = [((p['min'], p['max']), '', '', g) for p, g in las('buller') if p['min'] >= 55]
    return ut


def _hela(g):
    """Avrundar till hela meter utan att kanter korsar varandra."""
    import shapely
    return shapely.set_precision(g, 1.0)


def bullerytor(rader, ram):
    """Buller i en ruta: en yta per band, utan små glipor och öar så att formen går att läsa."""
    import shapely
    band = {}
    for b, _, _, g in rader:
        band.setdefault(b, []).append(shapely.make_valid(shapely.clip_by_rect(g, *ram.bounds)))
    ut = []
    for (lo, hi), gs in sorted(band.items()):
        delar = []
        # Smala halsar och spetsar tas bort, eftersom Apples karta har svårt att fylla sådana ytor.
        g = shapely.union_all(gs).buffer(5, quad_segs=2).buffer(-8, quad_segs=2).buffer(3, quad_segs=2).simplify(6)
        for d in _delar(_hela(g)):
            if d.geom_type == 'Polygon' and d.area >= 800:
                delar.append(shapely.Polygon(d.exterior, [r for r in d.interiors if shapely.Polygon(r).area >= 800]))
        ut.append((f'över {lo} dBA' if hi >= 100 else f'{lo}–{hi} dBA', '', '', shapely.MultiPolygon(delar)))
    return ut


def lansstyrelserna(kod, bbox, crs):
    import numpy as np, pyproj, shapely
    import lansstyrelsen
    T = pyproj.Transformer.from_crs(3006, crs, always_xy=True)
    ut = {}
    for L in lansstyrelsen.nationella_lager(kod, bbox):
        rader = []
        for (namn, detalj, lank), g in L['o']:
            if crs != 3006:
                g = shapely.transform(g, lambda xy: np.column_stack(T.transform(xy[:, 0], xy[:, 1])))
            if L['id'] == 'strandskydd':
                namn = ''
            rader.append((namn, detalj, lank, g if g.geom_type == 'Point' else g.simplify(5)))
        ut[L['id']] = rader
    return ut


def former(g, e0, n0):
    ut = []

    def ring(c):
        p = []
        for x, y in c:
            q = (round(x - e0), round(y - n0))
            if not p or p[-1] != q:
                p.append(q)
        return [v for q in p for v in q]
    for d in _delar(g):
        if d.geom_type == 'Point':
            ut.append([0, ring(d.coords)])
        elif d.geom_type == 'LineString':
            r = ring(d.coords)
            if len(r) >= 4:
                ut.append([1, r])
        elif d.geom_type == 'Polygon':
            ringar = [ring(r.coords) for r in [d.exterior, *d.interiors]]
            if len(ringar[0]) >= 8:
                ut.append([2] + [r for r in ringar if len(r) >= 8])
    return ut


def rutor(adresser):
    """Rutorna som har minst en adress."""
    e0, n0 = adresser['o']
    return sorted({((e0 + r[1]) // RUTA, (n0 + r[2]) // RUTA) for s in adresser['s'] for r in s[1]})


def bygg(kid):
    import pyproj, shapely
    mapp, kod, crs = KOMMUNER[kid]
    a = json.load(open(PORTAL + mapp + 'adresser.json', encoding='utf-8'))
    R = rutor(a)
    x0, y0 = min(r[0] for r in R) * RUTA - KANT, min(r[1] for r in R) * RUTA - KANT
    x1, y1 = (max(r[0] for r in R) + 1) * RUTA + KANT, (max(r[1] for r in R) + 1) * RUTA + KANT
    bbox = pyproj.Transformer.from_crs(crs, 3006, always_xy=True).transform_bounds(x0, y0, x1, y1)
    data = lansstyrelserna(kod, bbox, crs)
    if kid == 'goteborg':
        data.update(goteborg())
    ut = f'{PORTAL}karta/{kid}/'
    shutil.rmtree(ut, ignore_errors=True)
    os.makedirs(ut)
    global _data, _trad, _ut
    _data, _ut = data, ut
    _trad = {lid: shapely.STRtree([r[3] for r in rader]) for lid, rader in data.items()}
    with multiprocessing.get_context('fork').Pool() as p:
        per = p.map(_ruta, R, chunksize=4)
    tot = {lid: round(sum(x[lid] for x in per) / 1e6, 2) for lid in data}
    print(f'{kid}: {len(R)} rutor, {sum(tot.values()):.1f} MB, största {max(sum(x.values()) for x in per) / 1e3:.0f} kB', tot)


def skriv_lista():
    har = {}
    for kid in KOMMUNER:
        filer = sorted(os.listdir(f'{PORTAL}karta/{kid}')) if os.path.isdir(f'{PORTAL}karta/{kid}') else []
        if filer:
            # Alla rutor i en kommun har samma lager, även när de är tomma.
            har[kid] = list(json.load(open(f'{PORTAL}karta/{kid}/{filer[0]}', encoding='utf-8'))['l'])
    with open(PORTAL + 'karta/lager.json', 'w', encoding='utf-8') as f:
        json.dump({'lager': {k: {'titel': t, 'text': x, 'kalla': s} for k, (t, x, s) in LAGER.items()}, 'kommuner': har},
                  f, ensure_ascii=False, indent=1)


def _ruta(r):
    """Skriver en ruta och ger storleken per lager."""
    import shapely
    i, j = int(r[0]), int(r[1])
    e0, n0 = i * RUTA, j * RUTA
    ram = shapely.box(e0 - KANT, n0 - KANT, e0 + RUTA + KANT, n0 + RUTA + KANT)
    lager = {}
    for lid, alla in _data.items():
        rader = [alla[k] for k in sorted(_trad[lid].query(ram, predicate='intersects'))]
        if lid == 'buller':
            rader = bullerytor(rader, ram)
        lager[lid] = []
        for namn, detalj, lank, g in rader:
            f = former(g if g.geom_type == 'Point' else _hela(shapely.make_valid(shapely.clip_by_rect(g, *ram.bounds))), e0, n0)
            if f:
                lager[lid].append([namn, detalj, lank, f])
    with open(f'{_ut}{i}_{j}.json', 'w', encoding='utf-8') as f:
        json.dump({'o': [e0, n0], 'l': lager}, f, ensure_ascii=False, separators=(',', ':'))
    return {lid: len(json.dumps(o, separators=(',', ':'))) for lid, o in lager.items()}


if __name__ == '__main__':
    if sys.argv[1:] == ['hamta']:
        hamta()
    elif sys.argv[1:2] == ['bygg']:
        for kid in sys.argv[2:] or KOMMUNER:
            bygg(kid)
        skriv_lista()
    else:
        print(__doc__)
