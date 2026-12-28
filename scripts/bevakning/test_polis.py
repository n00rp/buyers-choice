#!/usr/bin/env python3
"""Tester för polis.py med påhittade händelser: python3 -m unittest discover -s scripts/bevakning"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import polis


def platser():
    p = polis.Platser.__new__(polis.Platser)
    p.bygg({"Provgatan": (100, 200, 50), "Backa Torg": (5, 5, 5)},
           {"Provtorget": (300, 400, 0), "Testby": (1, 1, 0), "Backa": (7, 7, 0)},
           {"Testby": (500, 600, 9000), "Backa": (8, 8, 900)})
    return p


def h(summary="Larm om brand på Provgatan.", **k):
    return {"id": 1, "name": "3 december 09.05, Brand, Göteborg", "type": "Brand", "summary": summary,
            "url": "/aktuellt/handelser/2026/december/3/3-december-09.05-brand-goteborg/", **k}


class Plats(unittest.TestCase):
    def setUp(self):
        self.p = platser()

    def test_gata_gar_fore_omrade(self):
        self.assertEqual(self.p("Rån i Testby, på Provgatan.")[0], "Provgatan")

    def test_omrade_gar_fore_hallplats_med_samma_namn_och_radien_begransas(self):
        self.assertEqual(self.p("Rån i Testby."), ("Testby", 500, 600, 1500))

    def test_genitiv_och_flera_ord(self):
        self.assertEqual(self.p("Bråk vid Provtorgets hållplats.")[0], "Provtorget")
        self.assertEqual(self.p("Bråk vid Backa torg.")[0], "Backa Torg")

    def test_malet_for_en_resa_raknas_inte(self):
        self.assertIsNone(self.p("Olycka på E6 i riktning mot Testby."))

    def test_vanliga_ord(self):
        self.assertIsNone(self.p("Backa undan, säger polisen."))
        self.assertEqual(self.p("Brand i Backa.")[0], "Backa")
        self.assertIsNone(self.p("Skadad man, centrala Göteborg."))


class Handelser(unittest.TestCase):
    def test_rad(self):
        self.assertEqual(polis.tolka([h()], platser()), [[
            1, "Brand", "2026-12-03T09:05", "Provgatan", 100, 200, 50,
            "https://polisen.se/aktuellt/handelser/2026/december/3/3-december-09.05-brand-goteborg/"]])

    def test_utan_plats_sparas_utan_lage(self):
        self.assertEqual(polis.tolka([h("Larm om brand.")], platser())[0][3:7], [None] * 4)

    def test_urval(self):
        bort = [h(type="Försvunnen person"), h(type="Sammanfattning natt"), h(type="Övrigt"),
                h(name="3 december 09.05, Brand, Borås"), h(name="Brand, Göteborg"), h(url="https://example.com/2026/")]
        self.assertEqual(polis.tolka(bort, platser()), [])

    def test_sla_ihop(self):
        gammal, fore, efter = [1, "Brand", "2025-01-01T10:00"], [2, "Rån", "2026-12-01T10:00"], [2, "Rån, grovt", "2026-12-01T10:00"]
        ny = [3, "Stöld", "2026-12-03T10:00"]
        self.assertEqual(polis.sla_ihop([gammal, fore], [efter, ny], "2026-12-28"), [ny, efter])


if __name__ == "__main__":
    unittest.main()
