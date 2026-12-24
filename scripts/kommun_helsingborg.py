"""Bygger portalens datafiler för Helsingborg ur stadens öppna data (CC BY 4.0, oppnadata.helsingborg.se).

Helsingborgs server spärrar anrop från molnmiljöer, så filerna laddas ned i en
webbläsare och läggs i /tmp/geo/helsingborg/ med namnen nedan (se FILER).

Bygge: python3 scripts/kommun_helsingborg.py   -> portal/k/helsingborg/

Adresser, fastigheter, gällande detaljplaneområden och förskolor från staden,
skolor från Skolverket. Allt räknas om från WGS 84 till SWEREF 99 TM (EPSG:3006).
Planerna har bara planbeteckning, inte typ, namn eller datum.
Beroenden: numpy, shapely, pyproj.
"""
import collections, json, os, re, sys

sys.path.insert(0, os.path.dirname(__file__))
import kommun_ngp as ngp
import lager_alla

RAW = '/tmp/geo/helsingborg/'
OUT = ngp.PORTAL + 'k/helsingborg/'
KOD = '1283'
BAS = 'https://oppnadata.helsingborg.se/sbf/'
FILER = {'adr.gpkg': BAS + 'regioner_och_stader/adresser/adresser.gpkg',
         'plan.gpkg': BAS + 'regioner_och_stader/gallande_detaljplaneomraden/gallande_detaljplaneomraden.gpkg',
         'fast.gpkg': BAS + 'regioner_och_stader/fastigheter_och_samfalligheter/fastigheter_och_samfalligheter.gpkg',
         'forskola.gpkg': BAS + 'utbildning_kultur_och_sport/skolor/forskola.gpkg'}


def bygg():
    import numpy as np, shapely
    from pyproj import Transformer
    for f, u in FILER.items():
        if not os.path.exists(RAW + f):
            sys.exit(f'Saknar {RAW + f}. Ladda ned {u} i en webbläsare.')
    os.makedirs(OUT + 'm', exist_ok=True)
    T = Transformer.from_crs(4326, 3006, always_xy=True).transform
    tr = lambda g: shapely.transform(g, lambda c: np.column_stack(T(c[:, 0], c[:, 1])))

    adr = []
    for p, g, srs in ngp.gpkg_rader(RAW + 'adr.gpkg'):
        assert srs == 4326, srs
        if not p.get('Gatunamn'):
            continue
        x, y = T(g.x, g.y)
        nr = ((p.get('Nummer') or '') + (p.get('Bokstavstillägg') or '')).strip()
        adr.append((p['Gatunamn'].strip(), nr, round(x), round(y), (p.get('Stad') or 'Helsingborg').strip()))
    seen, u = set(), []
    for a in adr:
        if (a[0], a[1], a[4]) not in seen:  # samma gatunamn i två orter är två gator
            seen.add((a[0], a[1], a[4]))
            u.append(a)
    adr = u
    pts = shapely.points(np.array([[a[2], a[3]] for a in adr], dtype=float))

    plans = []
    for p, g, _ in ngp.gpkg_rader(RAW + 'plan.gpkg'):
        g = tr(g)
        plans.append((p, g if g.is_valid else g.buffer(0)))
    cov = collections.defaultdict(set)
    ai, gi = shapely.STRtree([g for _, g in plans]).query(pts, predicate='intersects')
    for i, j in zip(ai, gi):
        cov[int(i)].add(int(j))
    used = sorted({j for v in cov.values() for j in v})
    remap = {j: n for n, j in enumerate(used)}
    # [beteckning, typ, namn, plankarta, planbeskrivning, laga kraft]; staden publicerar bara beteckningen
    ptab = [[plans[j][0].get('PlanID') or '', 'Gällande plan', '', '', '', ''] for j in used]

    # fastigheter: beteckning "TRAKT BLOCK:ENHET", area summerad över fastighetens ytor
    fast = []
    for p, g, _ in ngp.gpkg_rader(RAW + 'fast.gpkg'):
        if p.get('detaljtyp') not in ('FASTIGHET', 'FASTO') or not p.get('trakt') or not p.get('blockenhet'):
            continue
        fast.append((f"{p['trakt']} {p['blockenhet']}", tr(g)))
    farea = collections.Counter()
    for b, g in fast:
        farea[b] += g.area
    fmap = {}
    ai, gi = shapely.STRtree([g for _, g in fast]).query(pts, predicate='intersects')
    for i, j in zip(ai, gi):
        fmap[int(i)] = fast[int(j)][0]

    E0, N0 = min(a[2] for a in adr), min(a[3] for a in adr)
    streets = collections.OrderedDict()
    order = sorted(enumerate(adr), key=lambda t: (t[1][0].lower(), int(re.match(r'\d*', t[1][1]).group() or 0), t[1][1]))
    for i, a in order:
        streets.setdefault((a[0], a[4]), []).append((i, [a[1], a[2] - E0, a[3] - N0] + sorted(remap[j] for j in cov.get(i, []))))
    seq = [i for rows in streets.values() for i, _ in rows]
    s_out = [[name, [r for _, r in rows], po] for (name, po), rows in streets.items()]
    json.dump({'o': [E0, N0], 's': s_out}, open(OUT + 'adresser.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    json.dump({'pfx': '', 'p': ptab}, open(OUT + 'planer.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    json.dump({'src': '', 'url': '', 'f': []}, open(OUT + 'framtid.json', 'w'))

    rows = []
    for i in seq:
        bet = fmap.get(i)
        rows.append([-1, -1, None, None, -1, None, None, None, None, None, None, [], bet,
                     round(farea[bet]) if bet else None, -1, -1, None])
    B = 5000
    for f in os.listdir(OUT + 'm'):
        os.remove(OUT + 'm/' + f)
    for s in range(0, len(rows), B):
        json.dump(rows[s:s + B], open(f'{OUT}m/{s // B}.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    gm = json.load(open(ngp.PORTAL + 'miljo-meta.json'))
    meta = {k: gm[k] for k in ('leqb', 'maxb', 'radon')}
    meta.update({'cols': gm['cols'] + ['geoteknik'], 'block': B})
    json.dump(meta, open(OUT + 'miljo-meta.json', 'w'), ensure_ascii=False)

    pre = []
    for p, g, _ in ngp.gpkg_rader(RAW + 'forskola.gpkg'):
        x, y = T(g.x, g.y)
        drift = 'Kommunal' if 'Helsingborgs stad' in (p.get('huvudman') or '') else ('Enskild' if p.get('huvudman') else '')
        pre.append([p.get('namn') or 'Förskola', round(x), round(y), p.get('gatuadress') or '', '', drift])
    sk = ngp.skolor(KOD)
    json.dump({'stops': [], 'schools': sk, 'pre': pre, 'shops': [], 'pharm': []},
              open(OUT + 'service.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    print(f'helsingborg: {len(adr)} adresser, {len(cov)} i plan, {len(ptab)} planer, '
          f'{sum(1 for r in rows if r[12])} med fastighet, {len(sk)} skolor, {len(pre)} förskolor')

    ngp.registrera({'id': 'helsingborg', 'namn': 'Helsingborg', 'kommun': 'Helsingborgs stad', 'kod': KOD,
                    'org': 'Helsingborgs stad', 'ngp': 0, 'har': {}, 'hamtad': '2026-11-28',
                    'karta': 'https://helsingborg.se/',
                    'saknas': 'trafikbuller, luftkvalitet, skyfall, översvämning och markradon',
                    'kt': {
                        'b-map-src': 'Adresspunkter ur Helsingborgs stads adressregister. Avstånd fågelvägen från adresspunkten. Håll muspekaren över en punkt för namnet.',
                        'b-plan-src': 'Källa: Helsingborgs stad, gällande detaljplaneområden (öppna data, CC BY 4.0). Staden publicerar planernas gränser och beteckning, inte plantyp, namn eller plankarta. Fråga staden om plankartan. Adresspunkten har jämförts med planernas gränser.',
                        'b-miljo-lead': 'Vatten och mark vid adresspunkten, så långt Helsingborgs stad har öppna data per adress.',
                        'b-fut-lead': 'Planerade projekt och pågående detaljplaner i närheten.',
                        'b-fut-note': '<b>Pågående detaljplaner</b> finns som öppna data från Helsingborgs stad men ingår inte i portalen än.',
                        'b-kallor': [['Adresser och fastigheter', 'Helsingborgs stad, öppna data (CC BY 4.0)'],
                                     ['Gällande detaljplaner', 'Helsingborgs stad, gällande detaljplaneområden (CC BY 4.0)'],
                                     ['Förskolor', 'Helsingborgs stad, förskolor (CC BY 4.0)'],
                                     ['Förorenad mark', 'Länsstyrelserna, EBH-stödet, potentiellt förorenade områden (CC0)'],
                                     ['Riksintresse kulturmiljö', 'Riksantikvarieämbetet och länsstyrelserna (CC0)'],
                                     ['Skolor', 'Skolverkets skolenhetsregister, aktiva skolenheter'],
                                     ['Fastighetsavgift', 'Skatteverket, belopp och procent för inkomståret 2026']]}})
    ngp.sokindex()
    lager_alla.lagg_till('helsingborg')


if __name__ == '__main__':
    bygg()
