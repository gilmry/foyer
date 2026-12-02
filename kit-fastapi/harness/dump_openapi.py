"""Relevé du spec que l'app FastAPI génère depuis son code, pour comparer ou amorcer un contrat.

Le contrat du projet, `openapi/todos.openapi.json`, s'écrit en CONCEPTION (skills/contrat-api.md,
élément 0) : il n'est jamais régénéré depuis le code. Ce script écrit donc un RELEVÉ, par défaut
dans `harness/rapports/contrat/genere.openapi.json` (non versionné). Le gate `verify` (C1) compare
la forme du contrat à celle du code ; un écart se corrige dans le code, ou s'écrit à la main dans le
contrat par une décision tracée. `--vers <fichier>` écrit ailleurs (amorcer un contrat, ou un essai)."""
from __future__ import annotations

import json
import os
import sys
from pathlib import Path

os.environ.setdefault("TODO_SERVE_STATIC", "0")  # pas besoin du front pour relever le spec
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from app.http.api import app  # noqa: E402

out = ROOT / "harness" / "rapports" / "contrat" / "genere.openapi.json"
if len(sys.argv) == 3 and sys.argv[1] == "--vers":
    out = Path(sys.argv[2]).resolve()
elif len(sys.argv) != 1:
    sys.exit("usage : dump_openapi.py [--vers <fichier>]")
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(app.openapi(), indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
print(f"Spec relevé depuis le code : {out}")
