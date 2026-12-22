"""Règles C1 (par opération servie) et P1 du gate `verify` de kit-php, jouées sur le poste par
harness/run-verify.sh après harness/verify.php. Bibliothèque standard seule.

- C1, contrat : il décrit les schémas de sécurité `sessionCookie` (cookie) et `bearerToken`
  (porteur) ; toute opération sur les todos exige une identité et documente le refus 401 ; le
  jeton porteur ne s'obtient que depuis la session, sans identifiants (SEC-K35) ; la session
  partielle du second facteur (`preauthCookie`, ADR-003) n'ouvre que les trois opérations du
  second facteur, et la vérification du code n'accepte qu'elle (SEC-K38).
- C1, adaptateur vanilla : chaque opération de `TodoApp\\Application::OPERATIONS` (relevée par
  run-verify.sh, `servi-vanilla.json`) est au contrat, sans y être plus ouverte
  (harness/contrat_servi.py, `ecarts`). L'adaptateur apiplatform est jugé par la même fonction au
  démarrage de chaque cible jetable, sur la documentation qu'il produit (fuzz, DAST). Les
  opérations du contrat que vanilla ne sert pas sont écrites dans
  `harness/rapports/contrat/a-servir.txt` (connexion, inscription, émission de jeton : par décision,
  ADR-001 §6 ; il n'y a donc pas de `CONTRAT_COMPLET` ici, apiplatform sert tout le contrat).
  En identité déléguée (ADR-005), `Application::OPERATIONS_DELEGUEES` (`servi-vanilla-oidc.json`)
  est jugée de même.
- P1 : un projet dérivé ne garde aucune variable du kit d'exemple (harness/residus_kit.py).

    python3 -I harness/verify_c1_p1.py <servi-vanilla.json> <servi-vanilla-oidc.json>
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from harness.contrat_servi import VERBES, _securite, ecarts, reduire  # noqa: E402
from harness.residus_kit import regle_p1  # noqa: E402


def regles_du_contrat(contrat: dict) -> list[str]:
    sortie = []
    schemes = contrat.get("components", {}).get("securitySchemes", {})
    if schemes.get("bearerToken", {}).get("scheme") != "bearer" or schemes.get("sessionCookie", {}).get("in") != "cookie":
        sortie.append("C1: schémas de sécurité bearerToken / sessionCookie absents du contrat")
    for chemin, entree in sorted(contrat.get("paths", {}).items()):
        if not chemin.startswith("/api/todos"):
            continue
        for verbe in [v for v in entree if v in VERBES]:
            if not _securite(contrat, entree[verbe]):
                sortie.append(f"C1: {verbe.upper()} {chemin} n'exige pas d'identité dans le contrat")
            if "401" not in entree[verbe].get("responses", {}):
                sortie.append(f"C1: {verbe.upper()} {chemin} ne documente pas le refus 401")
    for chemin, entree in sorted(contrat.get("paths", {}).items()):
        for verbe in [v for v in entree if v in VERBES]:
            op = entree[verbe]
            requis = {nom for req in _securite(contrat, op) for nom in req}
            if op.get("operationId") == "issueToken" and (requis != {"sessionCookie"} or "requestBody" in op):
                sortie.append(f"C1: {verbe.upper()} {chemin} (issueToken) doit exiger la seule session, sans "
                              "identifiants dans le corps : aucun jeton sur le seul mot de passe (foyer#46)")
            if op.get("operationId") == "eraseAccount" and requis != {"sessionCookie"}:
                sortie.append(f"C1: {verbe.upper()} {chemin} (eraseAccount) doit exiger la seule session : "
                              "un jeton porteur n'efface pas un compte (ADR-002 §5)")
            attendu = SECOND_FACTEUR.get(op.get("operationId"))
            if attendu is None and "preauthCookie" in requis:
                sortie.append(f"C1: {verbe.upper()} {chemin} accepte la session partielle du second facteur "
                              "(preauthCookie), qui n'ouvre que les opérations du second facteur (ADR-003)")
            if attendu is not None and requis != attendu:
                sortie.append(f"C1: {verbe.upper()} {chemin} ({op.get('operationId')}) doit exiger "
                              f"{sorted(attendu)}, pas {sorted(requis)} (ADR-003)")
    return sortie


# Opérations du second facteur et identités qu'elles acceptent : le code se vérifie sur la seule
# session partielle ; l'enrôlement aussi depuis une session complète (réglage `facultatif`).
SECOND_FACTEUR = {
    "verifySecondFactor": {"preauthCookie"},
    "startSecondFactorEnrolment": {"preauthCookie", "sessionCookie"},
    "confirmSecondFactorEnrolment": {"preauthCookie", "sessionCookie"},
}


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        sys.exit(__doc__.rsplit("\n", 2)[-2])
    contrat = json.loads((ROOT / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))
    try:
        servi = json.loads(Path(argv[0]).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        servi = None
    echecs = regles_du_contrat(contrat)
    if not servi or not servi.get("paths"):
        echecs.append("C1: opérations servies par vanilla illisibles (Application::OPERATIONS)")
    else:
        echecs += ["C1: vanilla, " + e for e in ecarts(contrat, servi)]
        _, gardees, total = reduire(contrat, servi)
        servies = {(v, c) for c, e in servi["paths"].items() for v in e}
        a_servir = sorted(f"{v.upper()} {c}" for c, e in contrat.get("paths", {}).items()
                          for v in e if v in VERBES and (v, c) not in servies)
        sortie = ROOT / "harness" / "rapports" / "contrat"
        sortie.mkdir(parents=True, exist_ok=True)
        (sortie / "a-servir.txt").write_text("".join(o + "\n" for o in a_servir), encoding="utf-8")
        print(f"  vanilla sert {gardees} opération(s) sur {total} ; les autres : harness/rapports/contrat/a-servir.txt")
    try:
        servi_oidc = json.loads(Path(argv[1]).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        servi_oidc = None
    if not servi_oidc or not servi_oidc.get("paths"):
        echecs.append("C1: opérations servies par vanilla en identité déléguée illisibles (Application::OPERATIONS_DELEGUEES)")
    else:
        echecs += ["C1: vanilla en identité déléguée, " + e for e in ecarts(contrat, servi_oidc)]
        _, gardees, total = reduire(contrat, servi_oidc)
        print(f"  vanilla en identité déléguée sert {gardees} opération(s) sur {total}")
    echecs += regle_p1(ROOT)
    for e in echecs:
        print("  ✗ " + e)
    print("verify (C1 par opération servie, P1) : " + ("🔴" if echecs else "🟢"))
    return 1 if echecs else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
