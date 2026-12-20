#!/usr/bin/env bash
# ESLint des îlots (foyer#85), appelé par harness/run-lint.sh : rapport d'EXIGENCE DE JALON, jamais
# bloquant. Fichier identique dans les trois kits (avec frontend-todos/eslint.config.mjs et
# frontend-todos/scripts/eslint-sarif.mjs).
# Image node épinglée, utilisateur du poste, rien d'installé sur le poste : les sources de
# frontend-todos/ sont copiées (sans node_modules) dans le conteneur, `npm ci` y installe le verrou
# (réseau requis, comme la base de Trivy), ESLint écrit son JSON, converti en SARIF.
# Rapport : harness/rapports/lint/eslint.sarif (et eslint.json). Sortie : toujours 0.
#   bash harness/lint-front.sh [<dossier de sortie>]
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="${1:-$ROOT/harness/rapports/lint}"
NODE_IMAGE="${LINT_NODE_IMAGE:-node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb}"
mkdir -p "$SORTIE" && rm -f "$SORTIE/eslint.json" "$SORTIE/eslint.sarif" "$SORTIE/eslint-npm.txt"
if [ ! -f "$ROOT/frontend-todos/eslint.config.mjs" ]; then
  echo "lint des îlots (jalon) : ⚠ frontend-todos/eslint.config.mjs absent ; rien n'est bloqué"; exit 0
fi
nice -n 19 docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e npm_config_cache=/tmp/.npm \
  -v "$ROOT/frontend-todos":/src:ro -v "$SORTIE":/out "$NODE_IMAGE" sh -c '
    mkdir -p /tmp/front && cd /src && tar --exclude=./node_modules -cf - . | tar -xf - -C /tmp/front && cd /tmp/front \
    && npm ci --ignore-scripts --no-audit --no-fund --loglevel=error > /out/eslint-npm.txt 2>&1 \
    && { npx --no-install eslint --format json --output-file /out/eslint.json . > /dev/null 2>> /out/eslint-npm.txt; true; } \
    && [ -s /out/eslint.json ] && node scripts/eslint-sarif.mjs /out/eslint.json /tmp/front frontend-todos > /out/eslint.sarif'
if [ -s "$SORTIE/eslint.sarif" ]; then
  n="$(grep -o '"ruleId"' "$SORTIE/eslint.sarif" | wc -l | tr -d ' ')"
  echo "lint des îlots (jalon, non bloquant) : $n constat(s) d'ESLint — harness/rapports/lint/eslint.sarif, à trier en gate review"
else
  echo "lint des îlots (jalon) : ⚠ rapport non produit ($(tail -2 "$SORTIE/eslint-npm.txt" 2>/dev/null | tr '\n' ' ' | cut -c1-160)) ; rien n'est bloqué"
fi
exit 0
