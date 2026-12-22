#!/usr/bin/env bash
# CI local — rejoue tous les gates (mêmes commandes qu'en CI, DRY). Images sur bases publiques,
# construites à froid par ensure-images.sh. « Clone → bash docker/build.sh → bash harness/ci.sh ».
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Chaque gate rend son statut au journal du pilote (harness/evenement.sh), que lit l'UI Foyer :
# nom du script (e2e-smoke…), vert ou rouge. Un rouge arrête la CI, comme avant.
run() {
  echo ""; echo "▶ $*"
  local nom; nom="$(basename "${!#}" .sh | tr -c 'a-z0-9\n-' '-')"
  if "$@"; then bash "$ROOT/harness/evenement.sh" gate "$nom" vert 2>/dev/null || true
  else local code=$?; bash "$ROOT/harness/evenement.sh" gate "$nom" rouge 2>/dev/null || true; return "$code"; fi
}
# KIT_K8S=0 : le gate k8s n'est pas joué (poste sans k3d, kubectl, kustomize, helm, ou sans les
# ~2,5 Go qu'il demande). Il est alors écrit « non joué », jamais vert. Défaut : 1, joué.
# Un projet qui vise Sluis le joue toujours (AGENTS.md, section des gates).
KIT_K8S="${KIT_K8S:-1}"
# KIT_ATELIER=0 : le gate atelier (trois images, une compilation complète du back) n'est pas joué.
KIT_ATELIER="${KIT_ATELIER:-1}"
for reglage in KIT_K8S KIT_ATELIER; do
  case "${!reglage}" in 0|1) ;; *) echo "$reglage doit valoir 0 ou 1 (reçu : ${!reglage})" >&2; exit 2 ;; esac
done
non_joues=()

run bash "$ROOT/harness/run-verify.sh"      # structurel (G1/G2/G3/H1/C1/R1/P1/K1)
run bash "$ROOT/harness/run-plancher.sh"     # plancher mécanique : secrets, SBOM CycloneDX ; SCA en rapport de jalon
run bash "$ROOT/harness/run-lint.sh"         # lint : rapport de jalon, jamais bloquant
run bash "$ROOT/harness/run-sast.sh"         # SAST (Opengrep, règles locales, src/ + front, sans réseau) : plancher, échec fermé
run bash "$ROOT/harness/sast-autotest.sh"    # témoins : chaque règle signale ses témoins ; exceptions refusées ; rien de sauté
run bash "$ROOT/harness/mutants-autotest.sh" # le gate `mutants` est testé (tué, survivant, orphelin, sélection vide…)
run bash "$ROOT/harness/run-mutants.sh"     # mutants déclarés, tirés des exigences SEC-Kxx, rattachés aux CWE
run bash "$ROOT/harness/run-architecture.sh" # sens des dépendances entre couches, test par cas d'usage (A1-A5)
run bash "$ROOT/harness/run-contract.sh"    # client TYPÉ api.ts = celui que le contrat génère (opérations, schémas de sécurité, octets)
run bash "$ROOT/harness/front-autotest.sh"  # témoins : un octet d'écart, une opération non générée rougissent le gate contrat
run bash "$ROOT/harness/run-tests.sh"       # domaine + application (cargo test, sans DB) ; le code tient le contrat
run bash "$ROOT/harness/run-conformite.sh"  # Schemathesis : réponses réelles conformes au contrat (foyer#90)
run bash "$ROOT/harness/run-trace-sec.sh"   # chaque exigence SEC-xxx citée par un test (non joué sans conception)
run bash "$ROOT/harness/run-mutation.sh"    # mutation (cargo-mutants), périmètre borné : rouge sous harness/mutation/seuil.txt
run bash "$ROOT/harness/run-fuzz.sh"        # fuzz du contrat (Schemathesis), sqlx CQRS et sea-orm : aucune 5xx ni panique
run bash "$ROOT/harness/run-dast.sh"        # DAST actif (ZAP) contre la cible jetable : rouge hors du tri, ou sur une 5xx
run bash "$ROOT/harness/run-integration.sh" # PostgreSQL réel, login sans privilège — sqlx CQRS et sea-orm
run bash "$ROOT/harness/e2e-smoke.sh"       # serveur actix réel (correctness HTTP)
run env TODO_PERSISTENCE=orm bash "$ROOT/harness/e2e-smoke.sh"  # même parcours, adaptateur sea-orm
run env TODO_HTTP=axum bash "$ROOT/harness/e2e-smoke.sh"         # même parcours, second adaptateur HTTP (Axum)
run env TODO_HTTP=axum bash "$ROOT/harness/run-conformite.sh"    # le contrat servi par Axum
run env TODO_HTTP=axum bash "$ROOT/harness/run-fuzz.sh"          # fuzz du contrat contre Axum, deux persistances
run env TODO_HTTP=axum bash "$ROOT/harness/run-dast.sh"          # DAST actif contre Axum (rapport dast-axum/)
run bash "$ROOT/harness/e2e-chiffrement.sh" # port Chiffreur, quatre variantes, OpenBao dev (foyer#28)
run bash "$ROOT/harness/e2e-oidc.sh"        # identité déléguée (Keycloak dev), actix et axum
run bash "$ROOT/harness/e2e-restauration-cle.sh" # perte d'OpenBao : clé maîtresse restaurée depuis le dépôt (ADR-002)
run bash "$ROOT/harness/e2e-coffre-serveur.sh"   # OpenBao serveur : amorçage, AppRole, coupure d'accès, descellement (ADR-002)
run bash "$ROOT/harness/e2e-effacement.sh"       # par-personne : rotation + rewrap, effacement, sauvegardes restaurées (ADR-002)
if [ "$KIT_K8S" = 1 ]; then
  run bash "$ROOT/harness/e2e-k8s.sh"            # k3s jetable comme Sluis : zones, réseau fermé, reconstruction (ADR-004)
else
  echo ""; echo "⏭ k8s non joué (KIT_K8S=0) : architecture Sluis non prouvée par cette CI."
  non_joues+=(k8s)
fi
if [ "$KIT_ATELIER" = 1 ]; then
  run bash "$ROOT/harness/e2e-atelier.sh"        # atelier de retouche UX : rechargements, voyant et périmètre (#62, #73)
  run bash "$ROOT/harness/e2e-maquette.sh"       # maquette cliquable : front seul sur le contrat simulé
  run bash "$ROOT/harness/e2e-ui-foyer.sh"       # UI Foyer v0 : journal du pilote, page, commandes (#78)
else
  echo ""; echo "⏭ atelier, maquette et ui-foyer non joués (KIT_ATELIER=0)."
  non_joues+=(atelier maquette ui-foyer)
fi
run bash "$ROOT/harness/run-visual.sh"      # régression d'apparence (goldens Chromium)
run bash "$ROOT/harness/run-demo.sh"        # doc vivante : le parcours de référence filmé, vitrine assemblée (bloquant)
run bash "$ROOT/harness/repeter-deploiement.sh" # déploiement répété sur une cible jetable (Debian 12, sans compilateur)

echo ""
if [ "${#non_joues[@]}" = 0 ]; then
  echo "CI: 🟢 tous les gates bloquants sont verts."
else
  echo "CI: 🟢 tous les gates joués sont verts ; ⏭ non joués : ${non_joues[*]}."
fi
