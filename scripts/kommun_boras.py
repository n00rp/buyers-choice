"""Bygger Borås i portalen med Borås Stads egna öppna adresser (CC0) och planerna ur NGP.

Steg 1 (hämtning): python3 scripts/kommun_boras.py hamta  -> /tmp/geo/boras/adresser.json
Steg 2 (bygge):    python3 scripts/kommun_boras.py bygg [--ngp ngp-data/1490.geojson.gz]

Adresserna kommer från Borås Stads adress-API (kartportalen.boras.se, listat som öppna data
med CC0 i catalog.boras.se). Resten byggs som för andra NGP-kommuner av kommun_ngp.py.
Det här är en mellanlösning: när Lantmäteriets adresser finns byggs Borås om med
kommun_ngp.py --adresser belagenhetsadresser_kn1490.zip, så att alla kommuner har samma källa.
"""
import argparse, json, os, re, sys, urllib.request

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


def bygg(ngpvag):
    ngp.bygg(argparse.Namespace(
        kod='1490', id='boras', namn='Borås', kommun='Borås Stad', karta='https://www.boras.se/',
        ngp=ngpvag, adresser=RAW + 'adresser.json', hamtad='2026-11-29', utan_skolor=False,
        adresskalla='Borås Stad, adresser (öppna data, CC0)'))


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('steg', choices=['hamta', 'bygg'])
    ap.add_argument('--ngp', help='NGP-filen för 1490 från hamta_ngp.py')
    a = ap.parse_args()
    hamta() if a.steg == 'hamta' else bygg(a.ngp)
