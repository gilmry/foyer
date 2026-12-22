"""Verdict commun des contrôles dynamiques (harness/dast_verdict.py, identique à kit-fastapi) lu sur
le journal d'accès de CE kit (`ligne_de_journal`, src/http/mod.rs) : statuts comptés, 5xx rouge,
journal sans réponse lue rouge (échec fermé). Mêmes cas que kit-fastapi
(`tests/harness/test_dast_verdict.py`), en unittest : le kit n'a pas pytest. Joué par
`harness/run-tests.sh`.
"""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "harness"))

import dast_verdict as v  # noqa: E402

JOURNAL = "\n".join([
    "écoute sur 0.0.0.0 port 8080, http actix, persistance cqrs",
    'réponse "GET /api/health HTTP/1.1" 200',
    'réponse "POST /api/auth/login HTTP/1.1" 400',
    'réponse "GET /api/todos/{id} HTTP/1.1" 401',
])


class Verdict(unittest.TestCase):
    def test_les_statuts_du_journal_d_acces_sont_lus(self) -> None:  # @happy
        self.assertEqual(v.codes(JOURNAL), {"2": 1, "4": 2})
        self.assertEqual(v.raisons_du_rouge(v.codes(JOURNAL), []), [])

    def test_une_5xx_rougit(self) -> None:  # @negative
        journal = JOURNAL + '\nréponse "PATCH /api/todos/{id} HTTP/1.1" 500'
        self.assertEqual(v.raisons_du_rouge(v.codes(journal), []), ["1 réponse(s) 5xx de la cible"])

    def test_un_journal_sans_reponse_lue_rougit(self) -> None:  # @security — échec fermé
        self.assertEqual(v.codes("écoute sur 0.0.0.0 port 8080\nréponse 5xx 500 GET /x"), {})
        self.assertTrue(v.raisons_du_rouge({}, []))

    def test_une_regle_hors_du_tri_rougit(self) -> None:  # @negative
        self.assertEqual(v.raisons_du_rouge(v.codes(JOURNAL), ["10038"]), ["règle 10038 hors du tri"])


if __name__ == "__main__":
    unittest.main()
