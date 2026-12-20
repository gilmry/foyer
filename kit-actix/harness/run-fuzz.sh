#!/usr/bin/env bash
# Gate `fuzz` : PLANCHER (skills/gates.md, second motif d'entrée : revue humaine faible ; même règle
# que kit-fastapi, nivellement du 2026-12-20). Cible : « aucune erreur 5xx déclenchable par
# l'appelant », sur les DEUX persistances (sqlx CQRS, sea-orm), à partir du contrat versionné
# openapi/todos.openapi.json. Schemathesis (image épinglée par empreinte, la même que kit-fastapi et
# que le gate `conformite`), déterministe (graine fixe), seul contrôle `not_a_server_error`, plus
# d'exemples que `conformite`. Cible JETABLE et ISOLÉE (harness/cible-jetable.sh : réseau Docker
# interne, base à elle, aucun port publié). `logout` est exclu : il révoquerait le jeton du fuzz.
# Verdict : harness/fuzz/verdict.py (échoue fermé : opération en échec, persistance sans passage,
# réponse 5xx ou panique au journal du serveur, rapport absent).
# Rapport : harness/rapports/fuzz/<persistance>/ (JUnit, sortie.txt, cible.txt).
# FUZZ_EXEMPLES (60), FUZZ_PERSISTANCES ("cqrs orm") ; TODO_HTTP=axum : contre le second adaptateur
# HTTP (rapport fuzz-axum/).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/fuzz$([ "${TODO_HTTP:-actix}" = actix ] || echo "-$TODO_HTTP")"
ST="schemathesis/schemathesis:v4.34.4@sha256:1d25affc81d9ba08d6a6720ec645d6b95722b510d6ca69ff4395ef146d3270fe"
PERSISTANCES="${FUZZ_PERSISTANCES:-cqrs orm}"
source "$ROOT/harness/ensure-images.sh"; source "$ROOT/harness/cible-jetable.sh"
trap cible_nettoyer EXIT
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
DEBUT=$(date +%s)
cible_construire || { echo "fuzz : 🔴 rapport non produit (le serveur ne compile pas)"; exit 1; }

un_passage() {  # $1 : persistance
  local d="$SORTIE/$1"
  mkdir -p "$d"
  cible_demarrer "kit-fuzz-$$" "$1" "$d" || return 1
  # Le jeton passe par un fichier d'en-têtes monté, pas par la ligne de commande.
  printf 'Authorization: Bearer %s\n' "$CIBLE_JETON" > "$d/.entete"; chmod 600 "$d/.entete"
  nice -n 19 docker run --rm --network "$CIBLE_ID" -u "$(id -u):$(id -g)" -v "$ROOT/openapi":/contrat:ro -v "$d":/rapport \
    --entrypoint sh "$ST" -c 'exec schemathesis run /contrat/todos.openapi.json --url http://cible:8080 \
      -H "$(cat /rapport/.entete)" --checks not_a_server_error --exclude-operation-id logout \
      --max-examples "$0" --seed 1 --generation-deterministic --continue-on-failure \
      --report junit --report-dir /rapport' "${FUZZ_EXEMPLES:-60}" > "$d/sortie.txt" 2>&1
  echo $? > "$d/code"; rm -f "$d/.entete"
  docker logs "$CIBLE_ID-cible" > "$d/cible.txt" 2>&1
  cible_nettoyer
}

for p in $PERSISTANCES; do
  un_passage "$p" || { echo "  ✗ $p : la cible n'a pas démarré"; cible_nettoyer; }
done
# shellcheck disable=SC2086
python3 -I "$ROOT/harness/fuzz/verdict.py" "$SORTIE" "$(( $(date +%s) - DEBUT ))" $PERSISTANCES
