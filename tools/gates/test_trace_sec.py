"""Tests de trace_sec.py sur un projet synthétique (stdlib, hors réseau).

    python3 -m unittest tools/gates/test_trace_sec.py
"""
import os, sys, tempfile, unittest

sys.path.insert(0, os.path.dirname(__file__))
import trace_sec as t  # noqa: E402


class TraceSec(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()
        self.archi = self.ecrire("docs/archi.md", "| F1 | E | avérée | SEC-001 | x |\n- **SEC-002** — y\n- **SEC-003** — z\n")
        self.ecrire("tests/test_a.py", "def test_autrui_introuvable():\n    '''@security SEC-001'''\n")
        self.ecrire("tests/node_modules/x.js", "// SEC-999\n")
        self.tests = os.path.join(self.d, "tests")

    def ecrire(self, chemin, texte):
        plein = os.path.join(self.d, chemin)
        os.makedirs(os.path.dirname(plein), exist_ok=True)
        with open(plein, "w", encoding="utf-8") as h:
            h.write(texte)
        return plein

    def lancer(self, *plus):
        return t.main(["--exigences", self.archi, "--tests", self.tests, *plus])

    def test_au_fil_de_l_eau_une_exigence_non_couverte_ne_bloque_pas(self):
        self.assertEqual(self.lancer(), 0)

    def test_exigence_de_la_story_sans_test_bloque(self):
        self.assertEqual(self.lancer("--exige", "SEC-001"), 0)
        self.assertEqual(self.lancer("--exige", "SEC-001,SEC-002"), 1)

    def test_citation_d_une_exigence_inconnue_bloque(self):
        self.ecrire("tests/test_b.py", "# SEC-042\n")
        self.assertEqual(self.lancer(), 1)

    def test_complet_exige_un_test_ou_un_motif_ecrit(self):
        self.assertEqual(self.lancer("--complet"), 1)
        sans_raison = self.ecrire("docs/hors.md", "- SEC-002\n- SEC-003 : pentest avant release, ADR-012\n")
        self.assertEqual(self.lancer("--complet", "--hors-test", sans_raison), 1)
        motive = self.ecrire("docs/hors.md", "- SEC-002 : revue AppSec de la configuration TLS\n- SEC-003 : pentest avant release\n")
        self.assertEqual(self.lancer("--complet", "--hors-test", motive), 0)

    def test_dossier_de_tests_introuvable_bloque(self):
        with self.assertRaises(SystemExit):
            t.main(["--exigences", self.archi, "--tests", os.path.join(self.d, "testz")])

    def test_un_identifiant_prefixe_n_est_pas_une_exigence(self):
        archi = self.ecrire("docs/nfr.md", "SEC-001 et NFR-SEC-012\n")
        self.assertEqual(t.declarees([archi]), {"SEC-001"})

    def test_sans_aucune_exigence_declaree_le_gate_est_rouge(self):
        vide = self.ecrire("docs/vide.md", "rien\n")
        self.assertEqual(t.main(["--exigences", vide, "--tests", self.tests]), 1)

    def test_la_matrice_donne_le_fichier_et_la_ligne(self):
        r = t.juger(t.declarees([self.archi]), t.citations([self.tests]))
        self.assertTrue(r["matrice"]["SEC-001"][0].endswith("test_a.py:2"))
        self.assertEqual(r["sans_test"], ["SEC-002", "SEC-003"])


class CopiesDesKits(unittest.TestCase):
    def test_les_exigences_d_un_kit_ont_leur_serie(self):
        self.assertEqual(t.SEC.findall("SEC-K01 SEC-K30, SEC-012 ; pas SEC-K1, SEC-12, NFR-SEC-K02"),
                         ["SEC-K01", "SEC-K30", "SEC-012"])

    def test_les_trois_kits_portent_la_meme_version(self):
        ici = os.path.dirname(os.path.abspath(__file__))
        source = open(os.path.join(ici, "trace_sec.py"), encoding="utf-8").read()
        for kit in ("kit-actix", "kit-fastapi", "kit-php"):
            copie = os.path.join(ici, "..", "..", kit, "harness", "trace_sec.py")
            self.assertEqual(open(copie, encoding="utf-8").read(), source, kit)


if __name__ == "__main__":
    unittest.main()
