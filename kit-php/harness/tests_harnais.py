"""Tests des verdicts du harnais écrits en Python (tests/harness/test_*.py), sans pytest :
bibliothèque standard seule, joués sur le poste. Mêmes fichiers de test que kit-fastapi, qui les
joue par pytest ; ici, chaque fonction `test_*` est appelée, avec un dossier jetable quand elle
demande `tmp_path`. Exit 0 = tous verts.

    python3 -I harness/tests_harnais.py [<fichier de test>...]
"""
from __future__ import annotations

import importlib.util
import inspect
import sys
import tempfile
import traceback
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main(argv: list[str]) -> int:
    sys.path.insert(0, str(ROOT))  # `from harness import …`
    fichiers = [Path(a) for a in argv] or sorted((ROOT / "tests" / "harness").glob("test_*.py"))
    if not fichiers:
        print("tests du harnais : 🔴 aucun fichier de test")
        return 1
    passes, echecs = 0, []
    for f in fichiers:
        spec = importlib.util.spec_from_file_location("tests_harnais_" + f.stem, f)
        module = importlib.util.module_from_spec(spec)
        try:
            spec.loader.exec_module(module)
        except Exception:  # un module qui ne se charge pas est un échec, jamais un saut
            echecs.append((f.name, "import", traceback.format_exc(limit=3)))
            continue
        for nom, fonction in sorted(vars(module).items()):
            if not (nom.startswith("test_") and inspect.isfunction(fonction)):
                continue
            try:
                if "tmp_path" in inspect.signature(fonction).parameters:
                    with tempfile.TemporaryDirectory() as d:
                        fonction(tmp_path=Path(d))
                else:
                    fonction()
                passes += 1
            except Exception:
                echecs.append((f.name, nom, traceback.format_exc(limit=3)))
    for fichier, nom, trace in echecs:
        print(f"  ✗ {fichier}::{nom}\n{trace}")
    if echecs or not passes:
        print(f"tests du harnais : 🔴 {len(echecs)} échec(s), {passes} réussi(s)")
        return 1
    print(f"tests du harnais : 🟢 {passes} test(s)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
