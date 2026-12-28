#!/usr/bin/env python3
"""Hämtar parkeringar och städtider på gatorna från Göteborgs Stads öppna parkeringstjänst.

Körs av GitHub Actions varje natt (se .github/workflows/parkering.yml), eller för hand:

    GBG_APPID=... python3 scripts/bevakning/parkering.py

Nyckeln är gratis och hämtas på https://data-portal.stadsmiljo.goteborg.se (produkten
Parkeringsplatser). I GitHub ligger den som hemligheten GBG_APPID. Skriv den aldrig i repot.

Staden anger städtiderna som text, t.ex. "P-förbud tisdagar klockan 09.00 - 12.00 udda veckor".
Texten görs om till en regel (veckodag, tid, udda eller jämna veckor, del av året) som appen
räknar datum från. Text som inte går att tolka helt sparas som text, utan regel, så att appen
aldrig påminner på en gissning. Tjänstens egna datum används inte, eftersom de anger svensk tid
men är märkta som UTC.

Bara standardbiblioteket används.
"""
import datetime as dt
import json
import math
import os
import re
import sys
import time
import urllib.error
import urllib.request

ROT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
UT = os.path.join(ROT, "portal", "bevakning", "parkering.json")

# Läget och radien täcker hela kommunen. Utan dem svarar tjänsten 404.
API = "https://data.stadsmiljo.goteborg.se/parkingservice/api/v2.3/{}?latitude=57.7&longitude=11.95&radius=40000"
# Minsta antal rader som är rimligt. Är det färre lämnas den gamla filen orörd.
TJANSTER = {"CleaningZones": 300, "ResidentialParkings": 700, "PublicTollParkings": 400, "PublicTimeParkings": 900, "PrivateTollParkings": 500}
KOL = ["typ", "namn", "platser", "zon", "kostnad", "maxtid", "villkor", "stad", "ovrigt", "lage"]
DAGAR = ["måndag", "tisdag", "onsdag", "torsdag", "fredag", "lördag", "söndag"]
MAN = ["januari", "februari", "mars", "april", "maj", "juni", "juli", "augusti", "september", "oktober", "november", "december"]
REGEL = re.compile(
    rf"(?:P-förbud )?(?P<dag>{'|'.join(DAGAR)})(?:ar)?(?: (?P<v1>udda|jämna) veckor)? klockan (\d\d)\.(\d\d) - (\d\d)\.(\d\d)"
    rf"(?:(?: och)? (?P<v2>udda|jämna) veckor)?"
    rf"(?:(?: under tiden)? (?P<d1>\d+)(?::[ae])? (?P<m1>{'|'.join(MAN)}) - (?P<d2>\d+)(?::[ae])? (?P<m2>{'|'.join(MAN)}))?\.?", re.I)


def hamta(tjanst, nyckel):
    huvud = {"Ocp-Apim-Subscription-Key": nyckel, "Accept": "application/json", "User-Agent": "BuyersChoice/1.0"}
    for forsok in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(API.format(tjanst), headers=huvud), timeout=90) as r:
                return json.load(r)
        except Exception as e:
            if forsok == 2 or isinstance(e, urllib.error.HTTPError) and e.code in (401, 403):
                raise
            print(f"  försöker igen ({e})", file=sys.stderr)
            time.sleep(5)


def regel(text):
    """[veckodag 1-7, start och slut i minuter, 0 alla/1 udda/2 jämna veckor, från MMDD, till MMDD] eller None."""
    m = REGEL.fullmatch((text or "").strip())
    if not m:
        return None
    t = [int(g) for g in m.group(3, 4, 5, 6)]
    start, slut = t[0] * 60 + t[1], t[2] * 60 + t[3]
    if slut <= start or m["v1"] and m["v2"]:
        return None
    vecka = {"": 0, "udda": 1, "jämna": 2}[(m["v1"] or m["v2"] or "").lower()]
    fran, till = 101, 1231
    if m["d1"]:
        fran = (MAN.index(m["m1"].lower()) + 1) * 100 + int(m["d1"])
        till = (MAN.index(m["m2"].lower()) + 1) * 100 + int(m["d2"])
    return [DAGAR.index(m["dag"].lower()) + 1, start, slut, vecka, fran, till]


def sweref(lat, lon):
    """WGS 84 till SWEREF 99 12 00 (EPSG:3007), Gauss-Krüger enligt Lantmäteriet."""
    f = 1 / 298.257222101
    e2, n = f * (2 - f), f / (2 - f)
    a = 6378137 / (1 + n) * (1 + n**2 / 4 + n**4 / 64)
    s = math.sin(math.radians(lat))
    p = math.radians(lat) - s * math.cos(math.radians(lat)) * (
        e2 + (5 * e2**2 - e2**3) / 6 * s**2 + (104 * e2**3 - 45 * e2**4) / 120 * s**4 + 1237 * e2**4 / 1260 * s**6)
    d = math.radians(lon - 12)
    xi, eta = math.atan2(math.tan(p), math.cos(d)), math.atanh(math.cos(p) * math.sin(d))
    b = [n / 2 - 2 * n**2 / 3 + 5 * n**3 / 16 + 41 * n**4 / 180, 13 * n**2 / 48 - 3 * n**3 / 5 + 557 * n**4 / 1440,
         61 * n**3 / 240 - 103 * n**4 / 140, 49561 * n**4 / 161280]
    x = xi + sum(k * math.sin(2 * i * xi) * math.cosh(2 * i * eta) for i, k in enumerate(b, 1))
    y = eta + sum(k * math.cos(2 * i * xi) * math.sinh(2 * i * eta) for i, k in enumerate(b, 1))
    return a * y + 150000, a * x


def forenkla(p, tol=3.0):
    """Douglas-Peucker: tar bort punkter som ligger närmare linjen än tol meter."""
    if len(p) < 3:
        return p
    (ax, ay), (bx, by) = p[0], p[-1]
    dx, dy = bx - ax, by - ay
    l2 = dx * dx + dy * dy

    def av(q):
        t = max(0, min(1, ((q[0] - ax) * dx + (q[1] - ay) * dy) / l2)) if l2 else 0
        return math.hypot(q[0] - ax - t * dx, q[1] - ay - t * dy)
    i = max(range(1, len(p) - 1), key=lambda j: av(p[j]))
    if av(p[i]) <= tol:
        return [p[0], p[-1]]
    return forenkla(p[:i + 1], tol)[:-1] + forenkla(p[i:], tol)


def linjer(wkt):
    """Alla linjer, ytterkanter och punkter i en WKT som listor [x1, y1, x2, y2, …] i hela meter."""
    ut = []
    for bit in re.findall(r"\(([^()]+)\)", wkt or ""):
        p = []
        for par in bit.split(","):
            lon, lat = map(float, par.split()[:2])
            q = tuple(round(c) for c in sweref(lat, lon))
            if not p or p[-1] != q:
                p.append(q)
        ut.append([c for q in forenkla(p) for c in q])
    return ut


def ren(s):
    s = re.sub(r"\s+", " ", str(s if s is not None else "")).strip()
    return s or None


def antal(s):
    s = ren(s)
    return int(s) if s and s.isdigit() and int(s) > 0 else None


def bygg(svar):
    """Ger (parkeringar, städzoner, regler). En parkering kan finnas i flera listor och blir en rad."""
    regler, nr = [], {}

    def stad(text):
        text = ren(text)
        if text is None:
            return None
        text = re.sub(r"^P-förbud ", "", text)
        r = regel(text)
        nyckel = json.dumps(r) if r else text
        if nyckel not in nr:
            nr[nyckel] = len(regler)
            regler.append([stor(text), r])
        return nr[nyckel]

    alla = {}
    for tjanst, typ in (("PublicTollParkings", "avgift"), ("PublicTimeParkings", "tid"), ("ResidentialParkings", "boende"),
                        ("PrivateTollParkings", "bolag")):
        for p in svar[tjanst]:
            lage = linjer(p.get("wkt"))
            if not lage:
                continue
            extra = ren(p.get("extraInfo"))
            gata = typ != "bolag"
            st = stad(extra) if gata and extra and extra.startswith("P-förbud") else None
            ny = {"typ": typ, "namn": ren(p.get("name")), "platser": antal(p.get("parkingSpaces")), "zon": ren(p.get("residentialParkingArea")),
                  "kostnad": ren(p.get("parkingCost")), "maxtid": ren(p.get("maxParkingTime")) if gata else None,
                  "villkor": ren(p.get("maxParkingTimeLimitation")), "stad": st, "ovrigt": extra if st is None else None, "lage": lage}
            k = (gata, p["id"])
            g = alla.get(k)
            if g:
                for f, v in ny.items():
                    if g[f] is None:
                        g[f] = v
            else:
                alla[k] = ny
    zoner = []
    for z in svar["CleaningZones"]:
        lage = linjer(z.get("wkt"))
        if lage and ren(z.get("activePeriodText")):
            zoner.append([ren(z.get("streetName")), stad(z["activePeriodText"]), lage])
    parkeringar = sorted(([p[k] for k in KOL] for p in alla.values()), key=lambda r: json.dumps(r, ensure_ascii=False))
    return parkeringar, sorted(zoner, key=lambda r: json.dumps(r, ensure_ascii=False)), regler


def stor(s):
    return s[:1].upper() + s[1:]


def main():
    nyckel = os.environ.get("GBG_APPID", "").strip()
    if not nyckel:
        raise SystemExit("Hemligheten GBG_APPID saknas.")
    svar = {}
    for tjanst, minst in TJANSTER.items():
        svar[tjanst] = hamta(tjanst, nyckel)
        print(f"{tjanst}: {len(svar[tjanst])}")
        if len(svar[tjanst]) < minst:
            raise SystemExit(f"Oväntat få rader i {tjanst}. Filen lämnas orörd.")
    p, z, regler = bygg(svar)
    utan = [t for t, r in regler if r is None]
    print(f"{len(p)} parkeringar, {len(z)} städzoner, {len(regler)} städtider varav {len(utan)} bara som text")
    for t in utan:
        print("  ", t)
    if len(utan) > len(regler) * 0.4:
        raise SystemExit("För många städtider gick inte att tolka. Har staden ändrat texten?")
    rad = lambda x: json.dumps(x, ensure_ascii=False, separators=(",", ":"))
    try:
        gammal = json.load(open(UT, encoding="utf-8"))
        if (gammal["p"], gammal["z"], gammal["regler"]) == (p, z, regler) and gammal["uppdaterad"] == dt.date.today().isoformat():
            print("Inget nytt.")
            return
    except FileNotFoundError:
        pass
    with open(UT, "w", encoding="utf-8") as f:
        f.write(rad({"uppdaterad": dt.date.today().isoformat(), "kol": KOL})[:-1])
        for namn, lista in (("regler", regler), ("z", z), ("p", p)):
            f.write(f',"{namn}":[\n' + ",\n".join(map(rad, lista)) + "\n]")
        f.write("}\n")
    print(f"{os.path.getsize(UT) // 1024} kB")


if __name__ == "__main__":
    main()
