#!/usr/bin/env python3
"""Tester för parkering.py med påhittade parkeringar: python3 -m unittest discover -s scripts/bevakning"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import parkering as p


KONTROLL = [(57.7, 11.95, 147018.670, 6397871.271), (57.62, 11.75, 135060.525, 6388987.966), (57.8, 12.2, 161892.430, 6409025.059)]


class Regel(unittest.TestCase):
    def test_varje_vecka(self):
        self.assertEqual(p.regel("Onsdag klockan 02.00 - 07.00."), [3, 120, 420, 0, 101, 1231])

    def test_udda_veckor_och_del_av_aret(self):
        self.assertEqual(p.regel("P-förbud tisdagar klockan 09.00 - 12.00 udda veckor under tiden 15:e mars - 30:e april."), [2, 540, 720, 1, 315, 430])
        self.assertEqual(p.regel("Måndag klockan 09.00 - 12.00 jämna veckor under tiden 1:a oktober - 30 april."), [1, 540, 720, 2, 1001, 430])

    def test_stadens_andra_satt_att_skriva(self):
        self.assertEqual(p.regel("Tisdagar jämna veckor klockan 09.00 - 12.00 under tiden 15:e mars - 30:e april."), [2, 540, 720, 2, 315, 430])
        self.assertEqual(p.regel("Måndagar klockan 02.00 - 07.00 och udda veckor."), [1, 120, 420, 1, 101, 1231])
        self.assertEqual(p.regel("Torsdag klockan 09.00 - 12.00 1:a oktober - 30:e april."), [4, 540, 720, 0, 1001, 430])

    def test_okand_text_ger_ingen_regel(self):
        for t in ("P-förbud Må-Fr 07-17.", "Onsdag klockan 02.00 - 07.00. Gäller ej helgdag.", "Onsdag klockan 22.00 - 06.00.",
                  "Tisdag klockan 08.00 - 10.00 udda datum.", "Måndagar - fredagar klockan 09.00 - 11.00.", "Klockan 07.00 - 18.00.", "", None):
            self.assertIsNone(p.regel(t))


class Lage(unittest.TestCase):
    def test_sweref(self):
        # Kontrollvärden räknade med pyproj (EPSG:4326 till EPSG:3007).
        for lat, lon, x, y in KONTROLL:
            e, n = p.sweref(lat, lon)
            self.assertAlmostEqual(e, x, delta=0.01)
            self.assertAlmostEqual(n, y, delta=0.01)

    def test_linjer(self):
        self.assertEqual(len(p.linjer("MULTILINESTRING ((12.0 57.7, 12.001 57.7), (12.0 57.71, 12.0 57.711))")), 2)
        self.assertEqual(len(p.linjer("POINT (12.0 57.7)")[0]), 2)
        self.assertEqual(p.linjer(""), [])

    def test_forenkla(self):
        self.assertEqual(p.forenkla([(0, 0), (50, 1), (100, 0)]), [(0, 0), (100, 0)])
        self.assertEqual(len(p.forenkla([(0, 0), (50, 40), (100, 0)])), 3)


class Bygg(unittest.TestCase):
    def test_samma_parkering_i_tva_listor(self):
        g = {"id": "1", "name": "Provgatan", "wkt": "LINESTRING (12.0 57.7, 12.001 57.7)", "extraInfo": "P-förbud onsdagar klockan 02.00 - 07.00."}
        svar = {"PublicTollParkings": [{**g, "parkingCost": "7 kr/tim", "parkingSpaces": "5", "maxParkingTime": "24 tim"}],
                "PublicTimeParkings": [], "ResidentialParkings": [{**g, "residentialParkingArea": "X1", "parkingSpaces": "5"}],
                "PrivateTollParkings": [{"id": "1", "name": "P-huset", "wkt": "POINT (12.0 57.7)", "extraInfo": "Öppet dygnet runt.", "maxParkingTime": "24"}],
                "CleaningZones": [{"streetName": "Provgatan", "activePeriodText": "Onsdag klockan 02.00 - 07.00.", "wkt": g["wkt"]}]}
        rader, zoner, regler = p.bygg(svar)
        rader = [dict(zip(p.KOL, r)) for r in rader]
        self.assertEqual(len(rader), 2)
        gata = next(r for r in rader if r["namn"] == "Provgatan")
        self.assertEqual((gata["typ"], gata["zon"], gata["kostnad"], gata["platser"], gata["stad"], gata["ovrigt"]), ("avgift", "X1", "7 kr/tim", 5, 0, None))
        hus = next(r for r in rader if r["namn"] == "P-huset")
        self.assertEqual((hus["ovrigt"], hus["maxtid"], hus["stad"]), ("Öppet dygnet runt.", None, None))
        self.assertEqual(len(regler), 1)
        self.assertEqual(zoner[0][1], 0)


if __name__ == "__main__":
    unittest.main()
