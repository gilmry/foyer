"""Tests de la veille CWE-CAPEC : `python3 -I tools/cwe/tests/test_veille.py`.

Aucun réseau : les catalogues sont des faux qui rendent une version et un contenu fixés ; les
données et le cache vivent dans un dossier temporaire. Le dernier test rejoue une montée de
version complète (4.20 → 4.21) sur un projet minimal, de `sync` à `statut` et `proposer`.
"""
from __future__ import annotations

import contextlib
import io
import json
import shutil
import sys
import tempfile
import tomllib
import unittest
from pathlib import Path

ICI = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ICI))

import veille  # noqa: E402
from noyau import domaine, sources  # noqa: E402


def faiblesse(n, nom="", statut="Draft", capec=None):
    f = {"ID": str(n), "Name": nom or f"Faiblesse {n}", "Status": statut, "Description": "", "Abstraction": "Base"}
    if capec:
        f["RelatedAttackPatterns"] = [str(c) for c in capec]
    return f


class FauxCatalogue:
    def __init__(self, nom, version, contenu: bytes, panne=False):
        self.nom, self._v, self._c, self.panne, self.lectures = nom, version, contenu, panne, 0

    def version(self):
        if self.panne:
            raise OSError("hors ligne")
        return self._v

    def contenu(self):
        self.lectures += 1
        return self._c


def cwe_json(faiblesses):
    return json.dumps({"Weaknesses": faiblesses}).encode()


CAPEC_XML = (b'<?xml version="1.0"?><Attack_Pattern_Catalog xmlns="http://capec.mitre.org/capec-3" Version="3.9">'
             b'<Attack_Patterns><Attack_Pattern ID="66" Name="SQL Injection"/>'
             b'<Attack_Pattern ID="63" Name="Cross-Site Scripting"/></Attack_Patterns></Attack_Pattern_Catalog>')


class Domaine(unittest.TestCase):
    def test_comparer_ajout_retrait_modification(self):
        e = domaine.comparer("1", [faiblesse(79), faiblesse(89, statut="Draft")],
                             "2", [faiblesse(89, statut="Deprecated"), faiblesse(352)])
        self.assertEqual(e.ajoutees, ["CWE-352"])
        self.assertEqual(e.retirees, ["CWE-79"])
        self.assertEqual(e.modifiees, {"CWE-89": ["Status"]})

    def test_journal_marque_les_applicables(self):
        e = domaine.comparer("1", [faiblesse(89)], "2", [faiblesse(89, statut="Deprecated")])
        j = domaine.journaliser(e, "2026-12-05", {"CWE-89"})
        self.assertIn("CWE-89 ⚑ : Status", j)
        self.assertIn("À relire par les gardiens : CWE-89.", j)

    def test_journal_version_identique(self):
        e = domaine.comparer("1", [faiblesse(89)], "1", [faiblesse(89)])
        self.assertIn("Aucun changement", domaine.journaliser(e, "2026-12-05", set()))

    def test_index_signale_absente_et_depreciee(self):
        idx = domaine.indexer("4.21", [faiblesse(89, capec=[66]), faiblesse(613, statut="Deprecated")],
                              {"CAPEC-66": "SQL Injection"},
                              {"CWE-89": {}, "CWE-613": {}, "CWE-99999": {}})
        self.assertEqual(idx["faiblesses"]["CWE-89"]["capec"], [{"id": "CAPEC-66", "nom": "SQL Injection"}])
        self.assertEqual(idx["absentes_du_catalogue"], ["CWE-99999"])
        self.assertEqual(idx["depreciees"], ["CWE-613"])

    def test_seul_un_mutant_tue_couvre(self):
        mutants = [{"id": "M1", "protege": "SEC-a", "cwe": ["CWE-89"]},
                   {"id": "M2", "protege": "SEC-a", "cwe": ["CWE-79"]},
                   {"id": "M3", "protege": "SEC-b", "cwe": ["CWE-352"]}]
        c = domaine.couvrir(mutants, {"M1": "tué", "M2": "survivant"}, {"CWE-89", "CWE-79", "CWE-352"}, set())
        self.assertEqual(list(c.cwe_couvertes), ["CWE-89"])
        self.assertEqual(c.orphelines, ["CWE-79", "CWE-352"])
        self.assertEqual(c.par_exigence["SEC-a"], {"mutants": 2, "tués": 1, "survivants": 1, "non_joués": 0,
                                                   "cwe": ["CWE-89", "CWE-79"]})
        self.assertEqual(c.par_exigence["SEC-b"]["non_joués"], 1)

    def test_traces_fausses(self):
        mutants = [{"id": "M1", "protege": "S", "cwe": ["79"], "capec": ["66"]},
                   {"id": "M2", "protege": "S", "cwe": ["CWE-613"]},
                   {"id": "M3", "protege": "S", "cwe": ["CWE-787"]},
                   {"id": "M4", "protege": "S"}]
        c = domaine.couvrir(mutants, {}, {"CWE-79"}, {"CWE-79", "CWE-613", "CWE-787"}, {"CWE-613"})
        texte = "\n".join(c.erreurs)
        self.assertIn("M1 : `79` n'a pas la forme", texte)
        self.assertIn("M1 : `66` n'a pas la forme CAPEC", texte)
        self.assertIn("M2 : CWE-613 est dépréciée", texte)
        self.assertIn("M3 : CWE-787 n'est pas déclarée applicable", texte)
        self.assertEqual(c.sans_trace, ["M4"])

    def test_proposer_un_candidat_par_famille_jamais_instancie(self):
        familles = [{"id": "F-cmd", "cwe": ["CWE-77", "CWE-78"], "faute": "Shell.", "forme": "chaîne au shell"}]
        texte = domaine.proposer(["CWE-77", "CWE-78", "CWE-1"], familles, {}, "fastapi")
        d = tomllib.loads(texte)
        self.assertEqual(len(d["candidat"]), 1)
        self.assertEqual(d["candidat"][0]["cwe"], ["CWE-77", "CWE-78"])
        self.assertEqual(d["candidat"][0]["avant"], "À INSTANCIER")
        self.assertIn("Sans famille connue", texte)
        self.assertIn("CWE-1", texte)

    def test_familles_verifiees(self):
        erreurs = domaine.verifier_familles(
            [{"id": "F1", "cwe": ["CWE-1"], "faute": "Une. Deux. Trois.", "forme": "x"},
             {"id": "F1", "cwe": ["79"], "capec": ["CAPEC-1"], "faute": "Une.", "forme": ""}], {"CWE-79"})
        texte = "\n".join(erreurs)
        for attendu in ("F1 : aucune de ses CWE", "une phrase", "identifiant en double", "des CWE-<n>", "`forme` absente"):
            self.assertIn(attendu, texte)


class Sources(unittest.TestCase):
    def test_xml_avec_dtd_refuse(self):
        with self.assertRaises(ValueError):
            sources.noms_capec(b'<?xml version="1.0"?><!DOCTYPE a [<!ENTITY x "y">]><a>&x;</a>')

    def test_noms_capec(self):
        self.assertEqual(sources.noms_capec(CAPEC_XML), {"CAPEC-66": "SQL Injection", "CAPEC-63": "Cross-Site Scripting"})

    def test_cache_ecrit_atomiquement(self):
        with tempfile.TemporaryDirectory() as d:
            c = sources.Cache(Path(d))
            self.assertEqual(c.courante("cwe"), "")
            c.ecrire("cwe", "4.21", "json", b"{}")
            self.assertEqual((c.courante("cwe"), c.lire("cwe", "4.21")), ("4.21", b"{}"))
            self.assertEqual([p.name for p in (Path(d) / "cwe").iterdir() if p.name.endswith(".part")], [])


class MonteeDeVersion(unittest.TestCase):
    """De bout en bout, sans réseau : 4.20 puis 4.21, où une CWE tracée par un mutant est dépréciée."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.donnees = self.tmp / "donnees"
        self.donnees.mkdir()
        (self.donnees / "applicables.toml").write_text(
            '[[applicable]]\ncwe = "CWE-89"\n[[applicable]]\ncwe = "CWE-613"\n[[applicable]]\ncwe = "CWE-79"\n'
            '[[exclue]]\ncwe = "CWE-787"\nraison = "mémoire sûre"\n', encoding="utf-8")
        (self.donnees / "familles.toml").write_text(
            '[[famille]]\nid = "F-xss"\ncwe = ["CWE-79"]\ncapec = []\nfaute = "Valeur non échappée."\nforme = "rendu brut"\n',
            encoding="utf-8")
        self._donnees = veille.DONNEES
        veille.DONNEES = self.donnees
        self.addCleanup(setattr, veille, "DONNEES", self._donnees)
        self.cache = sources.Cache(self.tmp / "cache")
        projet = self.tmp / "projet"
        (projet / "tests/mutants").mkdir(parents=True)
        (projet / "rapports/mutants").mkdir(parents=True)
        (projet / "tests/mutants/catalogue.toml").write_text(
            '[[mutant]]\nid = "M-sql"\nprotege = "SEC-recherche"\ncwe = ["CWE-89"]\n'
            '[[mutant]]\nid = "M-session"\nprotege = "SEC-session"\ncwe = ["CWE-613"]\n', encoding="utf-8")
        (projet / "rapports/mutants/mutants.json").write_text(
            json.dumps([{"id": "M-sql", "verdict": "tué"}, {"id": "M-session", "verdict": "tué"}]), encoding="utf-8")
        self.projet = projet

    def lancer(self, f, *a, **k):
        sortie = io.StringIO()
        with contextlib.redirect_stdout(sortie):
            code = f(*a, **k)
        return code, sortie.getvalue()

    def sync(self, version, faiblesses, panne=False):
        cat = FauxCatalogue("cwe", version, cwe_json(faiblesses), panne)
        code, out = self.lancer(veille.sync, self.cache, False, cat, FauxCatalogue("capec", "3.9", CAPEC_XML),
                                aujourd_hui="2026-12-05")
        return code, out, cat

    def test_montee_de_version(self):
        v420 = [faiblesse(89, capec=[66]), faiblesse(613), faiblesse(79, capec=[63]), faiblesse(787)]
        code, out, _ = self.sync("4.20", v420)
        self.assertEqual(code, 0, out)
        code, out = self.lancer(veille.statut, self.projet, "fastapi", None)
        self.assertEqual(code, 0, out)
        self.assertIn("couvertes par un mutant tué : 2/3", out)

        # même version : rien n'est retéléchargé
        code, out, cat = self.sync("4.20", v420)
        self.assertEqual((code, cat.lectures), (0, 0), out)

        # 4.21 : CWE-613 dépréciée, CWE-1464 ajoutée
        v421 = [faiblesse(89, capec=[66]), faiblesse(613, statut="Deprecated"), faiblesse(79, capec=[63]),
                faiblesse(787), faiblesse(1464)]
        code, out, _ = self.sync("4.21", v421)
        self.assertEqual(code, 1, out)  # une applicable dépréciée rend l'index rouge
        self.assertIn("dépréciées, à remplacer dans applicables.toml : CWE-613", out)
        journal = (self.donnees / "journal-cwe.md").read_text(encoding="utf-8")
        self.assertIn("CWE 4.20 → 4.21", journal)
        self.assertIn("CWE-613 ⚑ : Status", journal)
        self.assertIn("**Ajoutées (1)** : CWE-1464", journal)

        # le mutant qui trace la CWE dépréciée rend `statut` rouge : la preuve de sensibilité
        code, out = self.lancer(veille.statut, self.projet, "fastapi", None)
        self.assertEqual(code, 1, out)
        self.assertIn("M-session : CWE-613 est dépréciée", out)

        # proposer : la CWE orpheline (79) reçoit un candidat de sa famille, ses CAPEC viennent de MITRE
        code, out = self.lancer(veille.proposer, self.projet, "fastapi", None, "tests/mutants/candidats.toml")
        self.assertEqual(code, 0, out)
        cand = tomllib.loads((self.projet / "tests/mutants/candidats.toml").read_text(encoding="utf-8"))["candidat"]
        self.assertEqual([(c["famille"], c["cwe"], c["capec"]) for c in cand], [("F-xss", ["CWE-79"], ["CAPEC-63"])])
        self.assertFalse((self.projet / "tests/mutants/catalogue.toml").read_text(encoding="utf-8").count("F-xss"))

    def test_hors_ligne_garde_le_cache(self):
        self.sync("4.20", [faiblesse(89), faiblesse(613), faiblesse(79)])
        code, out, _ = self.sync("4.21", [], panne=True)
        self.assertEqual(code, 0, out)
        self.assertIn("source injoignable", out)
        self.assertEqual(json.loads((self.donnees / "index.json").read_text(encoding="utf-8"))["version_cwe"], "4.20")

    def test_hors_ligne_sans_cache(self):
        code, out, _ = self.sync("4.21", [], panne=True)
        self.assertEqual(code, 2, out)


class DonneesDuDepot(unittest.TestCase):
    """Les fichiers versionnés eux-mêmes : applicables et familles cohérents, index à jour."""

    def test_verifier_vert(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(veille.verifier(), 0, out.getvalue())

    def test_index_couvre_les_applicables(self):
        idx = veille.index_versionne()
        if not idx:
            self.skipTest("index.json absent (premier `sync` pas encore fait)")
        self.assertEqual(set(idx["faiblesses"]), set(veille.applicables()))
        self.assertEqual(idx["depreciees"], [])
        self.assertIn("MITRE", idx["notice"])


if __name__ == "__main__":
    unittest.main()
