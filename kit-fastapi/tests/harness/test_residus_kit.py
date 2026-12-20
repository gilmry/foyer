"""Règle P1 du gate `verify` (harness/residus_kit.py) : inopérante dans le kit, armée dans un projet
dérivé dès que son registre porte l'origine ; elle rougit alors sur la première variable du kit
d'exemple restante."""
from __future__ import annotations

from pathlib import Path

from harness.residus_kit import origine, regle_p1, variables_du_kit

RACINE = Path(__file__).resolve().parents[2]
ANCIEN = "TO" + "DO_"  # écrit en deux morceaux : ce fichier ne doit pas se signaler lui-même


def _derive(racine: Path, ligne: str = "kit-origine: kit-fastapi @ 0123abc") -> None:
    (racine / "PROJET.md").write_text(f"# Registre\n\n```foyer-etat\n{ligne}\n```\n", encoding="utf-8")


def _reste(racine: Path) -> None:
    (racine / "app").mkdir(exist_ok=True)
    (racine / "app" / "config.py").write_text(f'ENV = os.environ.get("{ANCIEN}ENV")\n', encoding="utf-8")


def test_ici_p1_est_verte() -> None:  # @happy
    """Dans le kit : inopérante (pas de registre). Dans un projet dérivé : plus aucun reste."""
    assert regle_p1(RACINE) == []


def test_le_kit_sans_registre_garde_ses_variables(tmp_path) -> None:  # @happy
    _reste(tmp_path)
    assert origine(tmp_path) is None
    assert variables_du_kit(tmp_path) == [f"app/config.py:1 {ANCIEN}ENV"]
    assert regle_p1(tmp_path) == []


def test_un_projet_derive_rougit_sur_une_variable_du_kit(tmp_path) -> None:  # @negative
    _reste(tmp_path)
    (tmp_path / "harness").mkdir()
    (tmp_path / "harness" / "serve.sh").write_text(f"-e {ANCIEN}HTTP=fastapi\n", encoding="utf-8")
    _derive(tmp_path)
    assert origine(tmp_path) == "kit-fastapi @ 0123abc"
    echecs = regle_p1(tmp_path)
    assert len(echecs) == 1 and echecs[0].startswith("P1: 2 variable(s)")
    assert f"harness/serve.sh:1 {ANCIEN}HTTP" in echecs[0]


def test_la_ligne_kit_d_origine_arme_aussi_la_regle(tmp_path) -> None:  # @edge
    _reste(tmp_path)
    (tmp_path / "RETROFIT.md").write_text("- **Kit d'origine** : kit-fastapi @ 0123abcd (2026-12-20)\n", encoding="utf-8")
    assert regle_p1(tmp_path)


def test_un_registre_sans_origine_ecrite_ne_l_arme_pas(tmp_path) -> None:  # @edge
    _reste(tmp_path)
    _derive(tmp_path, "kit-origine: —")
    assert regle_p1(tmp_path) == []


def test_la_documentation_et_le_socle_ne_comptent_pas(tmp_path) -> None:  # @edge
    for chemin in ("AGENTS.md", "EVOLUTIONS.md", "docs/adr/ADR-001.md", "harness/mutants.py"):
        f = tmp_path / chemin
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(f"{ANCIEN}ENV\n", encoding="utf-8")
    (tmp_path / "socle.txt").write_text("harness/mutants.py\n", encoding="utf-8")
    _derive(tmp_path)
    assert regle_p1(tmp_path) == []
