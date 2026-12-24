"""Bygger portalens datafiler för Gävle kommun ur kommunens öppna data (CC0, catalog.gavle.se).

Steg 1 (hämtning): python3 scripts/kommun_gavle.py hamta   -> /tmp/geo/gavle/
Steg 2 (bygge):    python3 scripts/kommun_gavle.py bygg    -> portal/k/gavle/

Adresserna (med fastighetsbeteckning) och fastigheterna kommer ur Gävles baskarta,
detaljplanerna med länk till kommunens planarkiv, och geotekniska undersökningar.
Skolor från Skolverket. Allt räknas om till SWEREF 99 TM (EPSG:3006).
Gävle laddas först när någon söker där (portal/k/kommuner.json).
Beroenden: numpy, shapely, pyproj.
"""
import collections, json, os, re, sys, urllib.request, zipfile

sys.path.insert(0, os.path.dirname(__file__))
import kommun_ngp as ngp
import lager_alla

RAW = '/tmp/geo/gavle/'
OUT = ngp.PORTAL + 'k/gavle/'
CAT = 'https://catalog.gavle.se/store/1/resource/'
KOD = '2180'
FILER = {'adr.zip': 494, 'fast.zip': 500, 'plan.zip': 110, 'geotek.zip': 157}
PLANTYP = {'Ändring av detaljplan': 'Detaljplan ändring'}


def hamta():
    os.makedirs(RAW, exist_ok=True)
    for namn, r in FILER.items():
        with urllib.request.urlopen(CAT + str(r), timeout=600) as u, open(RAW + namn, 'wb') as f:
            f.write(u.read())
        with zipfile.ZipFile(RAW + namn) as z:
            z.extractall(RAW)
        print(namn, os.path.getsize(RAW + namn))


def bygg():
    import numpy as np, shapely
    from shapely.geometry import shape, Point
    from pyproj import Transformer
    os.makedirs(OUT + 'm', exist_ok=True)
    T10 = Transformer.from_crs(3010, 3006, always_xy=True).transform
    T84 = Transformer.from_crs(4326, 3006, always_xy=True).transform

    # adresser: "Gatunamn 12B" delas i gata och nummer
    adr = []
    for p, g, srs in ngp.gpkg_rader(RAW + 'baskarta-adresser.gpkg'):
        assert srs == 3010, srs
        if p['STATUS'] != 'Gällande' or not p['GATUADRESS']:
            continue
        m = re.match(r'^(.*?)\s+(\d+\s?[A-Za-zÅÄÖåäö]?(?:-\d+)?)$', p['GATUADRESS'].strip())
        gata, nr = (m.group(1), m.group(2).replace(' ', '')) if m else (p['GATUADRESS'].strip(), '')
        x, y = T10(g.x, g.y)
        adr.append((gata, nr, round(x), round(y), (p['POSTORT'] or 'Gävle').strip().title(), p.get('FBET')))
    seen, u = set(), []
    for a in adr:
        if (a[0], a[1], a[4]) not in seen:  # samma gatunamn i två orter är två gator
            seen.add((a[0], a[1], a[4]))
            u.append(a)
    adr = u
    pts = shapely.points(np.array([[a[2], a[3]] for a in adr], dtype=float))

    # detaljplaner med länk till planarkivet
    plans = []
    for f in json.load(open(RAW + 'detaljplaner.json'))['features']:
        if f.get('geometry'):
            g = shapely.transform(shape(f['geometry']), lambda c: np.column_stack(T84(c[:, 0], c[:, 1])))
            plans.append((f['properties'], g if g.is_valid else g.buffer(0)))
    cov = collections.defaultdict(set)
    ai, gi = shapely.STRtree([g for _, g in plans]).query(pts, predicate='intersects')
    for i, j in zip(ai, gi):
        cov[int(i)].add(int(j))
    used = sorted({j for v in cov.values() for j in v})
    remap = {j: n for n, j in enumerate(used)}
    ptab = []
    for j in used:
        p = plans[j][0]
        d = p.get('UPDDATUM') or ''
        lk = f'{d[:4]}-{d[4:6]}-{d[6:8]}' if re.match(r'^\d{8}$', d) else ''
        # [beteckning, typ, namn, plankarta, planbeskrivning, laga kraft]; länken går till planarkivet
        ptab.append([p.get('LMVAKT') or '', PLANTYP.get(p['TYP'], p['TYP']), (p.get('NAMN') or '').strip(),
                     p.get('PLANARKIV') or '', '', lk])

    # fastigheter: beteckning och area för ytan som adresspunkten ligger i
    fast = [(p['FBET'], g) for p, g, _ in ngp.gpkg_rader(RAW + 'baskarta-fastigheter.gpkg', 'baskarta_fastighet')
            if p.get('FBET') and g is not None and g.geom_type in ('Polygon', 'MultiPolygon')]
    fmap = {}
    ai, gi = shapely.STRtree([g for _, g in fast]).query(pts, predicate='intersects')
    for i, j in zip(ai, gi):
        fmap[int(i)] = j
    # samma fastighet kan bestå av flera ytor; arean är summan
    farea = collections.Counter()
    for b, g in fast:
        farea[b] += g.area

    # geotekniska undersökningar (punkter): avstånd till närmaste inom 250 m
    geo = []
    for f in json.load(open(RAW + 'geotekniska_undersokningar.json'))['features']:
        if f.get('geometry'):
            x, y = T84(*f['geometry']['coordinates'][:2])
            geo.append(Point(x, y))
    gtree = shapely.STRtree(geo)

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
        near = gtree.query(pts[i].buffer(250), predicate='intersects')
        gt = [0, min(round(geo[int(j)].distance(pts[i])) for j in near)] if len(near) else [0, None]
        j = fmap.get(i)
        bet = fast[j][0] if j is not None else adr[i][5]
        area = round(farea[bet]) if bet in farea else None
        rows.append([-1, -1, None, None, -1, None, None, None, None, None, None, [], bet, area, -1, -1, gt])
    B = 5000
    for f in os.listdir(OUT + 'm'):
        os.remove(OUT + 'm/' + f)
    for s in range(0, len(rows), B):
        json.dump(rows[s:s + B], open(f'{OUT}m/{s // B}.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    gm = json.load(open(ngp.PORTAL + 'miljo-meta.json'))
    meta = {k: gm[k] for k in ('leqb', 'maxb', 'radon')}
    meta.update({'cols': gm['cols'] + ['geoteknik'], 'block': B})
    json.dump(meta, open(OUT + 'miljo-meta.json', 'w'), ensure_ascii=False)

    sk = ngp.skolor(KOD)
    json.dump({'stops': [], 'schools': sk, 'pre': [], 'shops': [], 'pharm': []},
              open(OUT + 'service.json', 'w'), ensure_ascii=False, separators=(',', ':'))
    print(f'gavle: {len(adr)} adresser, {len(cov)} i plan, {len(ptab)} planer, '
          f'{sum(1 for r in rows if r[12])} med fastighet, {sum(1 for r in rows if r[16][1] is not None)} med geoteknik inom 250 m, {len(sk)} skolor')

    ngp.registrera({'id': 'gavle', 'namn': 'Gävle', 'kommun': 'Gävle kommun', 'kod': KOD, 'org': 'Gävle kommun',
                    'ngp': 0, 'har': {'geoteknik': 1}, 'hamtad': '2026-11-28',
                    'karta': 'https://gis.gavle.se/pubs/smart/?karta=planarkiv',
                    'saknas': 'trafikbuller, luftkvalitet, skyfall, översvämning och markradon',
                    'kt': {
                        'b-map-src': 'Adresspunkter ur Gävle kommuns baskarta. Avstånd fågelvägen från adresspunkten. Håll muspekaren över en punkt för namnet.',
                        'b-plan-src': 'Källa: Gävle kommun, detaljplaner (öppna data, CC0), med länk till kommunens planarkiv där plankarta och bestämmelser finns. Adresspunkten har jämförts med planernas gränser. En fastighet kan sträcka sig över fler planer än den som adresspunkten ligger i.',
                        'b-miljo-lead': 'Vatten och mark vid adresspunkten, så långt Gävle kommun har öppna data per adress.',
                        'b-fut-lead': 'Planerade projekt och pågående detaljplaner i närheten.',
                        'b-fut-note': '<b>Pågående detaljplaner</b> publicerar Gävle kommun bara som karttjänst för visning, inte som data per adress. De ingår därför inte än.',
                        'b-kallor': [['Adresser och fastigheter', 'Gävle kommun, baskartan (CC0)'],
                                     ['Gällande detaljplaner', 'Gävle kommun, detaljplaner med länk till planarkivet (CC0)'],
                                     ['Geotekniska undersökningar', 'Gävle kommun (CC0)'],
                                     ['Förorenad mark', 'Länsstyrelserna, EBH-stödet, potentiellt förorenade områden (CC0)'],
                                     ['Riksintresse kulturmiljö', 'Riksantikvarieämbetet och länsstyrelserna (CC0)'],
                                     ['Skolor', 'Skolverkets skolenhetsregister, aktiva skolenheter'],
                                     ['Fastighetsavgift', 'Skatteverket, belopp och procent för inkomståret 2026']]}})
    ngp.sokindex()
    lager_alla.lagg_till('gavle')


if __name__ == '__main__':
    {'hamta': hamta, 'bygg': bygg}[sys.argv[1] if len(sys.argv) > 1 else 'bygg']()
