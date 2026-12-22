"""Contrat réduit aux opérations que le code SERT, pour les contrôles dynamiques (fuzz, DAST).

Le contrat `openapi/todos.openapi.json` s'écrit en conception (skills/contrat-api.md, élément 0) et
peut décrire des opérations que le code ne sert pas encore, ou qu'un adaptateur ne sert pas par
décision (vanilla : ni connexion, ni inscription, ni émission de jeton, ADR-001 §6). Fuzzer ou
attaquer une opération non servie ne prouverait qu'un 404 : on la retire du contrat importé, et on
la compte. `reduire` est la même fonction que dans kit-fastapi.

Le spec « généré » vient de l'adaptateur lui-même (harness/cible-jetable.sh) : pour apiplatform,
la documentation qu'API Platform produit (`/api/docs.jsonopenapi`) ; pour vanilla,
`TodoApp\\Application::openapiServi()`, tiré de la liste par laquelle son routeur refuse tout le
reste. C'est ici la règle C1 par opération servie de kit-php (`ecarts`) : rouge si une opération
servie est absente du contrat, ou si l'adaptateur l'ouvre plus que le contrat (opération ouverte
quand le contrat exige une identité, schéma de sécurité que le contrat ne nomme pas). Un
adaptateur peut accepter MOINS de mécanismes que le contrat (vanilla : jeton porteur seul).
La FORME des opérations (paramètres, corps, codes) n'est pas comparée : le spec d'API Platform
nomme ses schémas à sa façon ; elle est éprouvée par le fuzz et les e2e.

usage : contrat_servi.py <genere.json> <sortie.json> [<url du serveur>]
Rouge (code 1) si aucune opération n'est servie, ou sur un écart."""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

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


def _securite(spec: dict, operation: dict) -> list[set[str]]:
    """Sécurité effective : celle de l'opération, sinon celle du document ; une alternative par
    exigence ; [] = ouverte."""
    exigences = operation["security"] if "security" in operation else spec.get("security", [])
    return [set(e) for e in exigences]


def ecarts(contrat: dict, genere: dict) -> list[str]:
    """C1 par opération servie : présence au contrat, et sécurité pas plus ouverte qu'au contrat."""
    sortie = []
    for chemin, entree in sorted(genere.get("paths", {}).items()):
        for verbe in [v for v in entree if v in VERBES]:
            au_contrat = contrat.get("paths", {}).get(chemin, {}).get(verbe)
            if au_contrat is None:
                sortie.append(f"{verbe.upper()} {chemin} : servie par l'adaptateur, absente du contrat")
                continue
            exige = _securite(contrat, au_contrat)
            servie = _securite(genere, entree[verbe])
            noms_contrat = set().union(*exige) if exige else set()
            if exige and not servie:
                sortie.append(f"{verbe.upper()} {chemin} : ouverte par l'adaptateur, le contrat exige une identité")
            for alternative in servie:
                if not alternative <= noms_contrat:
                    sortie.append(f"{verbe.upper()} {chemin} : schéma(s) {sorted(alternative - noms_contrat)} "
                                  "hors du contrat")
    return sortie


def main() -> int:
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__.rsplit("\n", 2)[-2])
    genere = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    contrat = json.loads((ROOT / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))
    reduit, gardees, total = reduire(contrat, genere)
    if len(sys.argv) == 4:
        reduit["servers"] = [{"url": sys.argv[3]}]
    Path(sys.argv[2]).write_text(json.dumps(reduit, ensure_ascii=False), encoding="utf-8")
    print(f"{gardees} opération(s) servie(s) sur {total} au contrat")
    erreurs = ecarts(contrat, genere)
    for e in erreurs:
        print("  ✗ C1 : " + e)
    return 0 if gardees and not erreurs else 1


if __name__ == "__main__":
    sys.exit(main())
