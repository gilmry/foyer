"""Chaque réponse de succès du contrat porte son exemple : la maquette ne sert que lui.

Sans exemple, Prism invente une réponse depuis le schéma (champs vides, `string`) : la maquette
montrerait alors ce que la conception n'a pas écrit. Le gate `maquette` lit ce verdict avant de
démarrer (`python3 harness/exemples_contrat.py [contrat]`, exit 1 et la liste des réponses nues).
Un exemple compte s'il est sur le média (`example`, `examples`) ou sur le schéma cité.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

CONTRAT = Path(__file__).resolve().parents[1] / "openapi" / "todos.openapi.json"
METHODES = {"get", "put", "post", "patch", "delete", "head", "options"}


def _resoudre(contrat: dict, objet: dict) -> dict:
    while "$ref" in objet:
        noeud: object = contrat
        for part in objet["$ref"].lstrip("#/").split("/"):
            noeud = noeud[part]  # type: ignore[index]
        objet = noeud  # type: ignore[assignment]
    return objet


def _a_un_exemple(contrat: dict, schema: dict) -> bool:
    schema = _resoudre(contrat, schema)
    if "example" in schema or "examples" in schema:
        return True
    if schema.get("type") == "array" and "items" in schema:
        return _a_un_exemple(contrat, schema["items"])
    return False


def reponses_sans_exemple(contrat: dict) -> list[str]:
    nues = []
    for chemin, operations in contrat.get("paths", {}).items():
        for methode, operation in operations.items():
            if methode not in METHODES:
                continue
            for code, reponse in operation.get("responses", {}).items():
                if not str(code).startswith("2"):
                    continue
                for media, contenu in (_resoudre(contrat, reponse).get("content") or {}).items():
                    if "example" in contenu or "examples" in contenu:
                        continue
                    if not _a_un_exemple(contrat, contenu.get("schema", {})):
                        nues.append(f"{methode.upper()} {chemin} {code} {media}")
    return nues


def main(argv: list[str]) -> int:
    chemin = Path(argv[1]) if len(argv) > 1 else CONTRAT
    nues = reponses_sans_exemple(json.loads(chemin.read_text(encoding="utf-8")))
    for nue in nues:
        print(f"  ✗ réponse sans exemple : {nue}")
    return 1 if nues else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
