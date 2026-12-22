"""Règle P1 du gate `verify` (harness/residus_kit.py, identique à kit-fastapi) : inopérante dans le
kit, armée dans un projet dérivé dès que son registre porte l'origine ; elle rougit alors sur la
première variable du kit d'exemple restante, hors du socle. Mêmes cas que kit-fastapi
(`tests/harness/test_residus_kit.py`), en unittest. Joué par `harness/run-tests.sh`.
"""
from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "harness"))

from residus_kit import origine, regle_p1, variables_du_kit  # noqa: E402

ANCIEN = "TO" + "DO_"  # en deux morceaux : ce fichier ne se signale pas lui-même


def _derive(racine: Path, ligne: str = "kit-origine: kit-actix @ 0123abc") -> None:
    (racine / "PROJET.md").write_text(f"# Registre\n\n```foyer-etat\n{ligne}\n```\n", encoding="utf-8")


def _reste(racine: Path) -> None:
    (racine / "src").mkdir(exist_ok=True)
    (racine / "src" / "config.rs").write_text(f'let env = std::env::var("{ANCIEN}ENV");\n', encoding="utf-8")


class P1(unittest.TestCase):
    def test_dans_le_kit_p1_est_inoperante(self) -> None:  # @happy
        self.assertIsNone(origine(ROOT))
        self.assertEqual(regle_p1(ROOT), [])

    def test_un_projet_derive_garde_une_variable_du_kit(self) -> None:  # @negative
        with tempfile.TemporaryDirectory() as d:
            racine = Path(d)
            _reste(racine)
            self.assertEqual(regle_p1(racine), [])  # sans registre : inopérante
            _derive(racine)
            self.assertEqual(origine(racine), "kit-actix @ 0123abc")
            echecs = regle_p1(racine)
            self.assertEqual(len(echecs), 1)
            self.assertIn(f"src/config.rs:1 {ANCIEN}ENV", echecs[0])

    def test_la_ligne_kit_d_origine_du_registre_arme_aussi(self) -> None:  # @edge
        with tempfile.TemporaryDirectory() as d:
            racine = Path(d)
            _reste(racine)
            (racine / "PROJET.md").write_text("- **Kit d'origine** : kit-actix @ 5668702\n", encoding="utf-8")
            self.assertTrue(regle_p1(racine))

    def test_le_socle_et_la_documentation_sont_hors_portee(self) -> None:  # @edge
        with tempfile.TemporaryDirectory() as d:
            racine = Path(d)
            _derive(racine)
            _reste(racine)
            (racine / "socle.txt").write_text("src/config.rs\n", encoding="utf-8")
            (racine / "docs").mkdir()
            (racine / "docs" / "a.md").write_text(f"{ANCIEN}ENV\n", encoding="utf-8")
            self.assertEqual(variables_du_kit(racine), [])


if __name__ == "__main__":
    unittest.main()
