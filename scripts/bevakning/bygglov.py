#!/usr/bin/env python3
"""Läser kungörelser om bygglov på Göteborgs Stads digitala anslagstavla och sparar dem med läge.

Körs av GitHub Actions varje dag (se .github/workflows/bevakning.yml), eller för hand:

    python3 scripts/bevakning/bygglov.py

Två sidor läses, en gång var:
  * grannehorande-fore-beslut   ansökningar där grannar får lämna synpunkter
  * kungorelser-efter-beslut    beslut om lov och förhandsbesked

Staden tar ned anslagen efter ungefär fem veckor. Därför läggs nya anslag till dem som redan
finns i portal/bevakning/bygglov.json, och de sparas i två år. Ett ärende är en rad: när
ansökan får ett beslut uppdateras raden.

Läget kommer från adressregistret: först adressen i anslaget, annars mitten av de adresser som
har samma fastighetsbeteckning. Anslag utan träff sparas utan läge och visas inte i appen.

Bara standardbiblioteket används.
"""
import datetime as dt
import glob
import html
import json
import os
import re
import sys
import urllib.request

ROT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PORTAL = os.path.join(ROT, "portal")
UT = os.path.join(PORTAL, "bevakning", "bygglov.json")

TAVLA = "https://goteborg.se/wps/portal/start/kommun-och-politik/goteborgs-stads-anslagstavla/"
SIDOR = {"ansokan": TAVLA + "grannehorande-fore-beslut", "beslut": TAVLA + "kungorelser-efter-beslut"}
SPARA_DAGAR = 730
UA = {"User-Agent": "buyers-choice-bevakning/1.0"}
KOL = ["dnr", "status", "atgard", "fastighet", "adress", "x", "y", "ungefar", "beslut", "datum", "svar", "upp", "ner"]
MAN = ["januari", "februari", "mars", "april", "maj", "juni", "juli", "augusti", "september", "oktober", "november", "december"]


def hamta(url):
    for forsok in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
                return r.read().decode("utf-8")
        except Exception as e:
            if forsok == 2:
                raise
            print(f"  försöker igen ({e})", file=sys.stderr)


def text(h):
    s = html.unescape(re.sub(r"<[^>]+>", " ", h)).replace("\xad", "")
    return re.sub(r"\s+", " ", s).strip()


def datum(s):
    """'1 februari 2027' -> '2027-02-01'."""
    m = re.match(r"(\d{1,2}) (\w+) (\d{4})", s or "")
    if not m or m[2].lower() not in MAN:
        return None
    return f"{m[3]}-{MAN.index(m[2].lower()) + 1:02d}-{int(m[1]):02d}"


def dela_plats(s):
    """'Hästevik 2:766 (Batterivägen 36)' -> ('Hästevik 2:766', 'Batterivägen 36')."""
    m = re.match(r"\s*(.+?)\s*(?:\((.+)\))?\s*$", s)
    fast, adr = m[1], (m[2] or "").strip()
    if fast.isupper():
        fast = re.sub(r"[^\W\d_]{2,}", lambda w: w[0].capitalize(), fast)
    return fast, adr


def stor(s):
    s = s.strip(" .,")
    return s[:1].upper() + s[1:]


def tolka(sida, status):
    """Ger (lista med anslag, antal anslag som inte gick att tolka)."""
    if 'id="bygglov-lista"' not in sida:
        raise ValueError(f"Hittar inte listan med anslag på sidan för {status}. Har staden ändrat sidan?")
    ut, fel = [], 0
    for bit in re.split(r'<h2 class="c-snippet__title">', sida.split('id="bygglov-lista"', 1)[1])[1:]:
        t = text(bit)
        d = re.match(r"\w+ \d{4}-\d+", t)
        upp = re.search(r"sätts upp: (\d+ \w+ \d{4})", t)
        ner = re.search(r"tas ned: (\d+ \w+ \d{4})", t)
        r = {"dnr": d and d[0], "status": status, "upp": datum(upp and upp[1]), "ner": datum(ner and ner[1]),
             "beslut": None, "datum": None, "svar": None}
        if status == "beslut":
            m = re.search(r"beslut på fastighet (.+?:\w+(?:\s*\([^)]*\))?),? (.+?)\.? Beslut: (.*?)\s*Ärendets diarienummer", t)
            if m:
                plats, r["atgard"] = m[1], stor(m[2])
                b = re.match(r"(.+?), (\d{4}-\d\d-\d\d)", m[3])
                if b:
                    r["beslut"], r["datum"] = stor(b[1]), b[2]
        else:
            m = re.search(r"har skickat ut (.+?) på fastigheten (.+?) med diarienummer", t)
            if m:
                plats, r["atgard"] = m[2], stor(m[1])
                s = re.search(r"senast (\d{4}-\d\d-\d\d)", t)
                # Staden skriver ibland fel år. Ett sista datum före anslaget visas inte.
                if s and r["upp"] and s[1] >= r["upp"]:
                    r["svar"] = s[1]
        if not (m and r["dnr"] and r["upp"]):
            fel += 1
            continue
        r["fastighet"], r["adress"] = dela_plats(plats)
        ut.append(r)
    return ut, fel


class Lage:
    """Slår upp läget för en adress eller fastighet i portalens adressregister."""

    def __init__(self):
        a = json.load(open(os.path.join(PORTAL, "adresser.json"), encoding="utf-8"))
        block = json.load(open(os.path.join(PORTAL, "miljo-meta.json"), encoding="utf-8"))["block"]
        e0, n0 = a["o"]
        self.adr, punkter = {}, []
        for gata, nummer in a["s"]:
            for r in nummer:
                p = (r[1] + e0, r[2] + n0)
                self.adr[self.nyckel(f"{gata} {r[0]}")] = (f"{gata} {r[0]}", p)
                punkter.append(p)
        self.fast = {}
        for f in glob.glob(os.path.join(PORTAL, "m", "*.json")):
            start = int(os.path.basename(f)[:-5]) * block
            for i, rad in enumerate(json.load(open(f, encoding="utf-8"))):
                if rad and rad[12]:
                    self.fast.setdefault(rad[12].upper(), []).append(punkter[start + i])

    @staticmethod
    def nyckel(s):
        return re.sub(r"\s+", "", s).lower()

    def __call__(self, fastighet, adress):
        """Ger (adress i registrets stavning, x, y, ungefärligt läge)."""
        gata = ""
        for del_ in re.split(r",| och |/", adress):
            m = re.match(r"\s*(\D+?)?\s*(\d+)\s*([A-Za-z]?)\b", del_)
            if not m:
                continue
            gata = m[1] or gata
            for nr in (m[2] + m[3], m[2]):
                hit = self.adr.get(self.nyckel(f"{gata} {nr}"))
                if hit:
                    return (hit[0], *hit[1], False)
        p = self.fast.get(fastighet.upper())
        if not p:
            return stor(adress), None, None, False
        x, y = (sum(c) / len(p) for c in zip(*p))
        spridd = max(((px - x) ** 2 + (py - y) ** 2) ** 0.5 for px, py in p) > 50
        return stor(adress), round(x), round(y), spridd


def slå_ihop(gamla, nya, idag):
    """Lägger nya anslag till de sparade. Ett beslut ersätter ansökan i samma ärende, aldrig tvärtom."""
    alla = {r["dnr"]: r for r in gamla}
    for r in nya:
        g = alla.get(r["dnr"])
        if g and g["status"] == "beslut" and r["status"] == "ansokan":
            continue
        if g and g["status"] == r["status"] and g["upp"] > r["upp"]:
            continue
        alla[r["dnr"]] = r
    grans = (dt.date.fromisoformat(idag) - dt.timedelta(days=SPARA_DAGAR)).isoformat()
    return sorted((r for r in alla.values() if r["upp"] >= grans), key=lambda r: (r["upp"], r["dnr"]), reverse=True)


def main():
    idag = dt.date.today().isoformat()
    nya = []
    for status, url in SIDOR.items():
        rader, fel = tolka(hamta(url), status)
        print(f"{status}: {len(rader)} anslag, {fel} utan läsbara uppgifter")
        if fel > 5 and fel > len(rader) * 0.2:
            raise SystemExit(f"För många anslag gick inte att tolka ({fel}). Har staden ändrat texten?")
        nya += rader
    lage = Lage()
    for r in nya:
        r["adress"], r["x"], r["y"], r["ungefar"] = lage(r["fastighet"], r["adress"])
    print(f"{sum(r['x'] is None for r in nya)} anslag utan läge")
    try:
        d = json.load(open(UT, encoding="utf-8"))
        gamla = [dict(zip(d["kol"], r)) for r in d["b"]]
    except FileNotFoundError:
        gamla = []
    alla = slå_ihop(gamla, nya, idag)
    with open(UT, "w", encoding="utf-8") as f:
        f.write(json.dumps({"uppdaterad": idag, "lankar": SIDOR, "kol": KOL}, ensure_ascii=False)[:-1] + ', "b": [\n')
        f.write(",\n".join(json.dumps([r[k] for k in KOL], ensure_ascii=False, separators=(",", ":")) for r in alla))
        f.write("\n]}\n")
    print(f"{len(alla)} ärenden sparade, {len(alla) - len(gamla)} fler än förut")


if __name__ == "__main__":
    main()
