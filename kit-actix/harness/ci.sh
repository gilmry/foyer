#!/usr/bin/env bash
# CI local — rejoue tous les gates (mêmes commandes qu'en CI, DRY). Images sur bases publiques,
# construites à froid par ensure-images.sh. « Clone → bash docker/build.sh → bash harness/ci.sh ».
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
run() { echo ""; echo "▶ $*"; "$@"; }

run bash "$ROOT/harness/verify.sh"          # plancher + structurel (G1/G2/H1/C1)
run bash "$ROOT/harness/run-contract.sh"    # client TYPÉ api.ts à jour vs OpenAPI (anti-drift)
run bash "$ROOT/harness/run-tests.sh"       # domaine + application (cargo test, sans DB)
run bash "$ROOT/harness/run-integration.sh" # PostgreSQL réel, login sans privilège — sqlx CQRS et sea-orm
run bash "$ROOT/harness/e2e-smoke.sh"       # serveur actix réel (correctness HTTP)
run env TODO_PERSISTENCE=orm bash "$ROOT/harness/e2e-smoke.sh"  # même parcours, adaptateur sea-orm
run bash "$ROOT/harness/e2e-chiffrement.sh" # port Chiffreur, quatre variantes, OpenBao dev (foyer#28)
run bash "$ROOT/harness/e2e-oidc.sh"        # connexion déléguée (Keycloak), identité interne
run bash "$ROOT/harness/e2e-restauration-cle.sh" # perte d'OpenBao : clé maîtresse restaurée depuis le dépôt (ADR-002)
run bash "$ROOT/harness/e2e-coffre-serveur.sh"   # OpenBao serveur : amorçage, AppRole, coupure d'accès, descellement (ADR-002)
run bash "$ROOT/harness/e2e-effacement.sh"       # par-personne : rotation + rewrap, effacement, sauvegardes restaurées (ADR-002)
run bash "$ROOT/harness/e2e-k8s.sh"              # k3s jetable comme Sluis : zones, réseau fermé, reconstruction (ADR-004)
run bash "$ROOT/harness/run-visual.sh"      # régression d'apparence (goldens Chromium)
run bash "$ROOT/harness/repeter-deploiement.sh" # déploiement répété sur une cible jetable (Debian 12, sans compilateur)

echo ""
echo "CI: 🟢 tous les gates bloquants sont verts."
