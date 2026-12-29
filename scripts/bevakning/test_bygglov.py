"""Kör: python3 -m unittest discover -s scripts/bevakning"""
import unittest

import bygglov as b

BORJAN = '<div id="bygglov-lista"><ul>'
RAM = ('<li><h2 class="c-snippet__title">{dnr}</h2><p>{t}</p>Datum då kungörelsen sätts upp: 28 december 2026<br>'
       'Datum då kungörelsen tas ned: 1 februari 2027</li>')


def sida(*anslag):
    return BORJAN + "".join(RAM.format(dnr=d, t=t) for d, t in anslag)


class Tolka(unittest.TestCase):
    def test_beslut(self):
        r, fel = b.tolka(sida(("SBN 2026-1", "Beviljat beslut p&aring; fastighet Testet 2:7 (Provv&auml;gen 36), Bygglov f&ouml;r nybyggnad av plank/mur.</p>"
                                             "<p>Beslut: Bygglov med startbesked, bifall, 2026-12-17.</p><p>&Auml;rendets diarienummer: SBN 2026-1.")), "beslut")
        self.assertEqual(fel, 0)
        self.assertEqual((r[0]["fastighet"], r[0]["adress"], r[0]["atgard"]), ("Testet 2:7", "Provvägen 36", "Bygglov för nybyggnad av plank/mur"))
        self.assertEqual((r[0]["beslut"], r[0]["datum"], r[0]["upp"], r[0]["ner"]),
                         ("Bygglov med startbesked, bifall", "2026-12-17", "2026-12-28", "2027-02-01"))

    def test_beslut_utan_skiljetecken_och_med_versaler(self):
        r, _ = b.tolka(sida(("SBN 2026-2", "Beviljat beslut på fastighet TESTET 75:1 (PROVGATAN 12) Bygglov för nybyggnad av tält Beslut: Bygglov, Bifall, 2026-10-07 Ärendets diarienummer:")), "beslut")
        self.assertEqual((r[0]["fastighet"], r[0]["adress"], r[0]["atgard"]), ("Testet 75:1", "PROVGATAN 12", "Bygglov för nybyggnad av tält"))

    def test_samfallighet_och_tomt_beslut(self):
        r, _ = b.tolka(sida(("SBN 2026-3", "Beviljat beslut på fastighet Testet S:1, Rivningslov för rivning av skärmtak. Beslut: , . Ärendets diarienummer: SBN 2026-3.")), "beslut")
        self.assertEqual((r[0]["fastighet"], r[0]["beslut"], r[0]["datum"]), ("Testet S:1", None, None))

    def test_ansokan(self):
        t = ("Stadsbyggnadsförvaltningen har skickat ut bygglov för tillbyggnad på hus på fastigheten Testet 1:1 (provgatan 2b) med diarienummer X på "
             "grannehörande. Eventuella synpunkter måste vara inskickade till förvaltningen senast {}")
        r, _ = b.tolka(sida(("SBN 2026-4", t.format("2027-01-15")), ("SBN 2026-5", t.format("2026-01-15"))), "ansokan")
        self.assertEqual((r[0]["atgard"], r[0]["fastighet"], r[0]["svar"]), ("Bygglov för tillbyggnad på hus", "Testet 1:1", "2027-01-15"))
        self.assertIsNone(r[1]["svar"])  # fel år i anslaget

    def test_tomt_anslag_raknas_och_andrad_sida_ger_fel(self):
        self.assertEqual(b.tolka(sida(("SBN 2026-6", "")), "beslut"), ([], 1))
        with self.assertRaises(ValueError):
            b.tolka("<html></html>", "beslut")


class SlaIhop(unittest.TestCase):
    def test_beslut_ersatter_ansokan(self):
        a = {"dnr": "1", "status": "ansokan", "upp": "2026-11-01"}
        c = {"dnr": "1", "status": "beslut", "upp": "2026-12-01"}
        self.assertEqual(b.slå_ihop([a], [c], "2026-12-28"), [c])
        self.assertEqual(b.slå_ihop([c], [a], "2026-12-28"), [c])

    def test_nedtagna_sparas_i_tva_ar(self):
        a = {"dnr": "1", "status": "beslut", "upp": "2025-06-01"}
        self.assertEqual(b.slå_ihop([a], [], "2026-12-28"), [a])
        self.assertEqual(b.slå_ihop([a], [], "2027-12-28"), [])


if __name__ == "__main__":
    unittest.main()
