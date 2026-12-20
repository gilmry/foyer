"""Contrat réduit aux opérations que le code SERT, pour les contrôles dynamiques (fuzz, DAST).

Le contrat `openapi/todos.openapi.json` s'écrit en conception (skills/contrat-api.md, élément 0) et
peut décrire des opérations que le code ne sert pas encore : elles se servent au fil des stories.
Fuzzer ou attaquer une opération non servie ne prouverait qu'un 404 : on la retire du contrat
importé, et on la compte. La comparaison contrat ↔ code est la règle C1 du gate `verify` (les
opérations pas encore servies y sont listées dans harness/rapports/contrat/a-servir.txt) ; ici, on
ne fait que filtrer. Rouge (code 1) si aucune opération n'est servie : rien ne serait mesuré.

usage : contrat_servi.py <sortie.json> [<url du serveur>]"""
from __future__ import annotations

import json
import os
import sys
from pathlib import Path

os.environ.setdefault("TODO_SERVE_STATIC", "0")
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

VERBES = ("get", "post", "put", "patch", "delete", "head", "options")


def reduire(contrat: dict, genere: dict) -> tuple[dict, int, int]:
    """(contrat réduit aux opérations servies, opérations gardées, opérations au contrat)."""
    servies = {(v, p) for p, e in genere.get("paths", {}).items() for v in e if v in VERBES}
    contrat = json.loads(json.dumps(contrat))
    total = gardees = 0
    for chemin in list(contrat.get("paths", {})):
        entree = contrat["paths"][chemin]
        for verbe in [v for v in entree if v in VERBES]:
            total += 1
            if (verbe, chemin) in servies:
                gardees += 1
            else:
                del entree[verbe]
        if not any(v in entree for v in VERBES):
            del contrat["paths"][chemin]
    return contrat, gardees, total


def main() -> int:
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__.rsplit("\n", 1)[-1])
    from app.http.api import app

    contrat = json.loads((ROOT / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))
    reduit, gardees, total = reduire(contrat, app.openapi())
    if len(sys.argv) == 3:
        reduit["servers"] = [{"url": sys.argv[2]}]
    Path(sys.argv[1]).write_text(json.dumps(reduit, ensure_ascii=False), encoding="utf-8")
    print(f"{gardees} opération(s) servie(s) sur {total} au contrat")
    return 0 if gardees else 1


if __name__ == "__main__":
    sys.exit(main())
