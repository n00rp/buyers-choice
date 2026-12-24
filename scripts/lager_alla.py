"""Lägger Länsstyrelsernas rikstäckande lager i en kommun som redan är byggd.

    python3 scripts/lansstyrelsen.py hamta      # rådata till /tmp/geo/lst/
    python3 scripts/lager_alla.py               # Göteborg, Partille, Gävle och Helsingborg
    python3 scripts/lager_alla.py gavle         # bara en kommun

Läser adresspunkterna ur adresser.json, skriver lager.json och kolumn 18 i m/*.json. Övriga
uppgifter ändras inte, så rådatan för resten av kommunen behövs inte. Kommuner som byggs med
kommun_ngp.py (t.ex. Borås) får lagren redan där.
"""
import json, os, sys

import kommun_ngp as ngp
import lansstyrelsen

# id -> (mapp i portal/, kommunkod, koordinatsystem)
KOMMUNER = {
    'goteborg': ('', '1480', 3007),
    'partille': ('k/partille/', '1402', 3007),
    'gavle': ('k/gavle/', '2180', 3006),
    'helsingborg': ('k/helsingborg/', '1283', 3006),
}


def lagg_till(kid):
    import numpy as np, pyproj, shapely
    mapp, kod, crs = KOMMUNER[kid]
    ut = ngp.PORTAL + mapp
    a = json.load(open(ut + 'adresser.json', encoding='utf-8'))
    e0, n0 = a['o']
    # samma ordning som raderna i m/*.json
    xy = np.array([[e0 + r[1], n0 + r[2]] for s in a['s'] for r in s[1]], dtype=float)
    if crs != 3006:
        T = pyproj.Transformer.from_crs(crs, 3006, always_xy=True)
        xy = np.column_stack(T.transform(xy[:, 0], xy[:, 1]))
    x0, y0 = xy.min(axis=0)
    x1, y1 = xy.max(axis=0)
    lager = lansstyrelsen.nationella_lager(kod, (x0 - 2000, y0 - 2000, x1 + 2000, y1 + 2000))
    traffar = ngp.lager_traffar(lager, shapely.points(xy))
    ngp.skriv_lager(ut, lager)

    meta = json.load(open(ut + 'miljo-meta.json', encoding='utf-8'))
    B = meta['block']
    n = 0
    for b in range((len(xy) + B - 1) // B):
        fil = f'{ut}m/{b}.json'
        rader = json.load(open(fil, encoding='utf-8'))
        for i, r in enumerate(rader):
            r = r[:18]
            # 16 = geoteknik, 17 = planbestämmelser: saknas i de kommuner som inte har dem
            r += [None, []][len(r) - 16:] if len(r) < 18 else []
            rader[i] = r + [traffar.get(b * B + i, [])]
            n += 1
        json.dump(rader, open(fil, 'w', encoding='utf-8'), ensure_ascii=False, separators=(',', ':'))
    if n != len(xy):
        raise SystemExit(f'{kid}: {n} rader i m/ men {len(xy)} adresser')
    meta['cols'] = meta['cols'][:16] + ['geoteknik', 'bestammelser', 'lager']
    json.dump(meta, open(ut + 'miljo-meta.json', 'w', encoding='utf-8'), ensure_ascii=False)
    print(f'{kid}: {n} adresser, {len(traffar)} med minst en träff')


if __name__ == '__main__':
    for kid in sys.argv[1:] or KOMMUNER:
        lagg_till(kid)
