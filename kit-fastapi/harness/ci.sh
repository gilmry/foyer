#!/usr/bin/env bash
# CI local — rejoue tous les gates (mêmes commandes qu'en CI, DRY). Images sur bases publiques,
# construites à froid par ensure-images.sh. « Clone → bash docker/build.sh → bash harness/ci.sh ».
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
run() { echo ""; echo "▶ $*"; "$@"; }

run bash "$ROOT/harness/run-verify.sh"      # structurel + le code tient le contrat OpenAPI (G1/G2/H1/C1/P1/D1/K1)
run bash "$ROOT/harness/run-plancher.sh"     # plancher mécanique : secrets, SBOM CycloneDX ; SCA en rapport de jalon
run bash "$ROOT/harness/run-lint.sh"         # lint : rapport de jalon, jamais bloquant
run bash "$ROOT/harness/run-sast.sh"         # SAST (Opengrep, règles locales, app/ + front, sans réseau) : plancher, échec fermé
run bash "$ROOT/harness/sast-autotest.sh"    # témoins : chaque règle signale ses témoins ; exceptions refusées ; rien de sauté
run bash "$ROOT/harness/run-architecture.sh" # sens des dépendances entre couches, cliquet des écarts hérités
run bash "$ROOT/harness/run-contract.sh"    # client TYPÉ committé = celui que le contrat génère (anti-drift)
run bash "$ROOT/harness/front-autotest.sh"  # témoins : un octet d'écart, une opération non générée rougissent le gate contrat
run bash "$ROOT/harness/run-pytest.sh"      # domaine + application + couche HTTP sur doubles (sans DB)
run bash "$ROOT/harness/run-trace-sec.sh"   # chaque exigence SEC-xxx citée par un test (non joué sans conception)
run bash "$ROOT/harness/mutants-autotest.sh" # le gate `mutants` est testé (tué, survivant, orphelin, sélection vide…)
run bash "$ROOT/harness/run-mutants.sh"     # mutants déclarés, tirés des exigences SEC et des règles suivies
run bash "$ROOT/harness/run-agents.sh"      # MCP + LangGraph sur modèle simulé, sans réseau
run bash "$ROOT/harness/run-integration.sh" # PostgreSQL réel, login sans privilège — CQRS **et** ORM
run bash "$ROOT/harness/e2e-smoke.sh"                    # adaptateur HTTP FastAPI (défaut)
run env TODO_HTTP=starlette bash "$ROOT/harness/e2e-smoke.sh"  # adaptateur HTTP Starlette (même contrat)
run bash "$ROOT/harness/run-mutation.sh"    # mutation (mutmut) : plancher, rouge sous harness/mutation/seuil.txt
run bash "$ROOT/harness/run-fuzz.sh"        # fuzz du contrat (Schemathesis), FastAPI et Starlette : aucune erreur 5xx
run env DAST_HTTP=fastapi bash "$ROOT/harness/run-dast.sh"    # DAST actif (ZAP) contre la cible jetable : rouge hors du tri, ou sur une 5xx
run env DAST_HTTP=starlette bash "$ROOT/harness/run-dast.sh"  # idem, second adaptateur HTTP
run bash "$ROOT/harness/e2e-chiffrement.sh"  # protection par personne : quatre variantes du chiffreur, 503 sans OpenBao
run bash "$ROOT/harness/e2e-restauration-cle.sh"  # clé maîtresse dans le dépôt (SOPS, age) : OpenBao perdu, tout se rouvre
run bash "$ROOT/harness/e2e-coffre-serveur.sh"    # OpenBao serveur scellé, AppRole, compromission, redémarrage
run bash "$ROOT/harness/e2e-effacement.sh"   # effacement cryptographique, rotation, sauvegardes restaurées, reconstruction totale
run bash "$ROOT/harness/e2e-maquette.sh"    # maquette cliquable : l'îlot sur l'API simulée depuis le contrat, sans base ni back
run bash "$ROOT/harness/run-visual.sh"      # régression d'apparence (goldens Chromium)
run bash "$ROOT/harness/run-demo.sh"        # doc vivante : le parcours de référence rejoué et filmé (bloquant)
run bash "$ROOT/harness/repeter-deploiement.sh"  # déploiement répété sur une cible jetable (2 montages × 4 combinaisons)

echo ""
echo "CI: 🟢 tous les gates bloquants sont verts."
