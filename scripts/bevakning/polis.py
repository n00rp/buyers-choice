#!/usr/bin/env python3
"""Hämtar polisens händelser i Göteborg och sparar typ, tid, plats och länk.

Körs av GitHub Actions några gånger per dag (se .github/workflows/polis.yml), eller för hand:

    python3 scripts/bevakning/polis.py

Källan är polisens öppna API, som ger de 500 senaste händelserna i länet. Kartpositionen där är
bara mitten av länet. Platsen läses därför ut ur texten, som ofta nämner en gata, en hållplats
eller en stadsdel. Namnen slås upp i uppgifter som portalen redan har:
  * gatornas adresser (adresser.json)
  * hållplatserna (service.json)
  * trakterna i fastighetsbeteckningarna, t.ex. Tuve i "Tuve 10:12" (m/*.json)

Polisens egen text sparas inte. Händelser där ingen plats hittas sparas utan läge. Försvunna
personer och meddelanden från presstjänsten tas inte med.

Bara standardbiblioteket används.
"""
import collections
import datetime as dt
import glob
import json
import os
import re
import statistics
import sys
import time
import urllib.parse
import urllib.request

ROT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PORTAL = os.path.join(ROT, "portal")
UT = os.path.join(PORTAL, "bevakning", "polis.json")

API = "https://polisen.se/api/events?" + urllib.parse.urlencode({"locationname": "Göteborg"})
UA = {"User-Agent": "BuyersChoice/1.0 (bostadsapp)"}
SPARA_DAGAR = 365
KOL = ["id", "typ", "tid", "plats", "x", "y", "r", "lank"]
MAN = ["januari", "februari", "mars", "april", "maj", "juni", "juli", "augusti", "september", "oktober", "november", "december"]
# Inte händelser på en plats, eller uppgifter om en enskild person.
UTELAMNA = ("Sammanfattning", "Övrigt", "Information", "Försvunnen person", "Polisinsats", "Kontroll")

# Namn som polisen använder men som inte finns som gata, hållplats eller trakt. De pekar på ett
# namn som finns och får en radie i meter.
ALIAS = {
    "Agnesberg": ("Agnesbergsvägen", 800),
    "Angereds centrum": ("Angered Centrum", 400), "Angereds torg": ("Angered Centrum", 400),
    "Angereds resecentrum": ("Angered Centrum", 400), "Angered": ("Angered Centrum", 1500),
    "Backaplan": ("Hjalmar Brantingsplatsen", 400), "Björkekärr": ("Stabbetorget", 800),
    "Botaniska": ("Botaniska Trädgården", 300), "Eriksberg": ("Eriksbergstorget", 700),
    "Frölunda": ("Frölunda Torg", 1500), "Västra Frölunda": ("Frölunda Torg", 1500),
    "Gamlestan": ("Gamlestads Torg", 800), "Gamlestaden": ("Gamlestads Torg", 800),
    "Gärdsås": ("Gärdsås Torg", 600), "Gustaf Dahlénsgatan": ("Gustaf Dalénsgatan", 400),
    "Hammarkullen": ("Hammarkullen", 800),
    "Hjällbo": ("Hjällbo", 800), "Högsbotorp": ("Axel Dahlströms Torg", 600),
    "Linné": ("Prinsgatan", 700), "Linnéstaden": ("Prinsgatan", 700),
    "Lövgärdet": ("Lövgärdets Centrum", 800), "Nils Ericssonplatsen": ("Nils Ericsonsplatsen", 200),
    "Otterhällan": ("Otterhällegatan", 300), "Rödbo": ("Rödbo Idrottsgata", 1500),
    "Vidkärr": ("Vidkärrsgatan", 600), "Olskroken": ("Olskrokstorget", 500),
    "Rannebergen": ("Rannebergen Centrum", 800), "Rymdtorget": ("Rymdtorget Spårvagn", 300),
    "Ullevi": ("Ullevi Södra", 400), "Valhallabadet": ("Valhallagatan", 300),
    "Vallhallabadet": ("Valhallagatan", 300),
}
# Felstavningar i polisens texter och namnet som ska visas i stället.
RATTA = {"Gamlestan": "Gamlestaden", "Gustaf Dahlénsgatan": "Gustaf Dalénsgatan", "Nils Ericssonplatsen": "Nils Ericsonsplatsen",
         "Vallhallabadet": "Valhallabadet"}
# Gator, hållplatser och trakter som också är vanliga ord eller syftar på något annat i texterna.
STOPP = {"backa", "bli", "bö", "bur", "garaget", "heden", "hult", "hög", "höga", "högen", "klara", "lid", "röd", "roten",
         "rud", "ryd", "skogen", "steken", "trädet", "åsen", "äspet", "polisen", "operan", "viadukten", "orion", "torp"}
STOPP_UNDANTAG = {"heden", "backa", "operan", "torp"}  # tillåts efter "i", "på" eller "vid"


def hamta():
    for forsok in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(API, headers=UA), timeout=60) as r:
                return json.load(r)
        except Exception as e:
            if forsok == 2:
                raise
            print(f"  försöker igen ({e})", file=sys.stderr)
            time.sleep(11)  # polisen vill ha minst tio sekunder mellan anropen


def yta(p):
    """Mitten av punkterna och en radie som täcker de flesta av dem."""
    x, y = statistics.median(a for a, _ in p), statistics.median(b for _, b in p)
    d = sorted(((a - x) ** 2 + (b - y) ** 2) ** 0.5 for a, b in p)
    return round(x), round(y), round(d[int((len(d) - 1) * 0.8)])


class Platser:
    """Ortnamn i Göteborg med läge. En gata går före en hållplats, som går före en trakt."""

    def __init__(self):
        a = json.load(open(os.path.join(PORTAL, "adresser.json"), encoding="utf-8"))
        block = json.load(open(os.path.join(PORTAL, "miljo-meta.json"), encoding="utf-8"))["block"]
        e0, n0 = a["o"]
        alla, gator = [], {}
        for gata, nummer in a["s"]:
            p = [(r[1] + e0, r[2] + n0) for r in nummer]
            alla += p
            gator[gata] = yta(p)
        hpl = collections.defaultdict(list)
        for s in json.load(open(os.path.join(PORTAL, "service.json"), encoding="utf-8"))["stops"]:
            hpl[s[0]].append((s[1], s[2]))
        trakt = collections.defaultdict(list)
        for f in glob.glob(os.path.join(PORTAL, "m", "*.json")):
            start = int(os.path.basename(f)[:-5]) * block
            for i, rad in enumerate(json.load(open(f, encoding="utf-8"))):
                m = rad and rad[12] and re.match(r"(.+?) \d+:", rad[12])
                if m:
                    trakt[m[1]].append(alla[start + i])
        self.bygg(gator, {k: yta(p) for k, p in hpl.items()},
                  {re.sub(r"\w+", lambda w: w[0].capitalize(), k): yta(p) for k, p in trakt.items() if len(p) >= 20})

    def bygg(self, gator, hpl, trakt):
        self.namn = {}  # gemener -> (rang, namn, x, y, r)
        for rang, d in ((2, trakt), (1, hpl), (0, gator)):
            for n, (x, y, r) in d.items():
                if rang == 1 and n.lower() in self.namn:
                    continue  # "i Kviberg" gäller området, inte hållplatsen Kviberg
                self.namn[n.lower()] = (rang, n, x, y, min(r, 1500))
        for n, (mal, r) in ALIAS.items():
            t = self.namn.get(mal.lower())
            if t:
                self.namn[n.lower()] = (2, RATTA.get(n, n), t[2], t[3], r)
        self.max = max((len(n.split()) for n in self.namn), default=1)

    def __call__(self, text):
        """Ger (namn, x, y, r) för den mest exakta platsen i texten, eller None."""
        # Målet för en resa är inte platsen för händelsen.
        text = re.sub(r"\b(?:i riktning mot|på väg mot|mot) [A-ZÅÄÖ][\w-]*(?: [A-ZÅÄÖ][\w-]*)*", " ", text)
        ord_ = [(m[0], m.start()) for m in re.finditer(r"[\w-]+", text)]
        basta = None
        i = 0
        while i < len(ord_):
            for n in range(min(self.max, len(ord_) - i), 0, -1):
                bit = [o for o, _ in ord_[i:i + n]]
                if not bit[0][0].isupper():
                    break
                nyckel = " ".join(bit).lower()
                hit = self.namn.get(nyckel) or (nyckel.endswith("s") and self.namn.get(nyckel[:-1])) or None
                fore = ord_[i - 1][0].lower() if i else ""
                if hit and nyckel in STOPP and not (nyckel in STOPP_UNDANTAG and fore in ("i", "på", "vid")):
                    hit = None
                if hit:
                    if basta is None or hit[0] < basta[0]:
                        basta = hit
                    i += n - 1
                    break
            i += 1
        return basta and basta[1:]


def tid(h):
    """Tiden då det hände, ur rubriken '28 december 11.11, …' och årtalet i länken."""
    m = re.match(r"(\d{1,2}) (\w+) (\d\d)\.(\d\d),", h["name"])
    ar = re.search(r"/handelser/(\d{4})/", h["url"])
    if not m or not ar or m[2].lower() not in MAN:
        return None
    return f"{ar[1]}-{MAN.index(m[2].lower()) + 1:02d}-{int(m[1]):02d}T{m[3]}:{m[4]}"


def tolka(handelser, platser):
    ut = []
    for h in handelser:
        if not h["name"].endswith(", Göteborg") or h["type"].startswith(UTELAMNA):
            continue
        t = tid(h)
        if not t or not h["url"].startswith("/"):
            continue
        p = platser(h["summary"]) or (None,) * 4
        ut.append([h["id"], h["type"], t, *p, "https://polisen.se" + h["url"]])
    return ut


def sla_ihop(gamla, nya, idag):
    """Nya uppgifter ersätter gamla om samma händelse. Polisen uppdaterar ibland texten."""
    alla = {r[0]: r for r in gamla}
    alla.update((r[0], r) for r in nya)
    grans = (dt.date.fromisoformat(idag) - dt.timedelta(days=SPARA_DAGAR)).isoformat()
    return sorted((r for r in alla.values() if r[2] >= grans), key=lambda r: (r[2], r[0]), reverse=True)


def main():
    handelser = hamta()
    if not isinstance(handelser, list) or len(handelser) < 50:
        raise SystemExit("Oväntat svar från polisens API. Filen lämnas orörd.")
    nya = tolka(handelser, Platser())
    if not nya:
        raise SystemExit("Inga händelser i Göteborg gick att tolka. Har polisen ändrat formatet?")
    print(f"{len(nya)} händelser i Göteborg, {sum(r[4] is not None for r in nya)} med plats")
    idag = dt.date.today().isoformat()
    try:
        d = json.load(open(UT, encoding="utf-8"))
    except FileNotFoundError:
        d = {"uppdaterad": None, "h": []}
    alla = sla_ihop(d["h"], nya, idag)
    if alla == d["h"] and d["uppdaterad"] == idag:
        print("Inget nytt.")
        return
    with open(UT, "w", encoding="utf-8") as f:
        f.write(json.dumps({"uppdaterad": idag, "kol": KOL}, ensure_ascii=False)[:-1] + ', "h": [\n')
        f.write(",\n".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) for r in alla))
        f.write("\n]}\n")
    print(f"{len(alla)} händelser sparade")


if __name__ == "__main__":
    main()
