#!/usr/bin/env bash
# Lint (foyer#56) : rapport d'EXIGENCE DE JALON (skills/gates.md), jamais bloquant ; trié en gate
# review au seuil du niveau CyFun visé. PHPStan (niveau 5) par son image officielle épinglée, sur
# src/ avec les dépendances du kit (vendor/, installé par ensure_vendor) : rien à ajouter au
# composer.json. PHPStan ne produit pas de SARIF (format imposé par tools/gates/ADR-outillage.md) :
# son rapport est en JSON, écart nommé. Rapport : harness/rapports/lint/phpstan.json.
# Îlots Svelte : ESLint, par harness/lint-front.sh (foyer#85), SARIF dans le même dossier.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PHPSTAN="${LINT_PHPSTAN:-ghcr.io/phpstan/phpstan:2-php8.3@sha256:9c80ce646b3aa21fb0bae0039600673c3fa2dcb5851fc1e5b9a7902a23288198}"
SORTIE="$ROOT/harness/rapports/lint"
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
source "$ROOT/harness/ensure-images.sh" && ensure_php_image && ensure_vendor || true
docker run --rm -u "$(id -u):$(id -g)" -v "$ROOT":/app:ro -w /app "$PHPSTAN" analyse --no-progress --level 5 \
  --memory-limit 1G --error-format json --autoload-file vendor/autoload.php src > "$SORTIE/phpstan.json" 2>/dev/null
n="$(sed -n 's/.*"totals":{"errors":\([0-9]*\),"file_errors":\([0-9]*\)}.*/\1 \2/p' "$SORTIE/phpstan.json" 2>/dev/null)"
if [ -n "$n" ]; then
  set -- $n
  echo "lint (jalon, non bloquant) : $(( $1 + $2 )) constat(s) de PHPStan niveau 5 — harness/rapports/lint/phpstan.json, à trier en gate review"
else
  echo "lint (jalon) : ⚠ rapport non produit (image de PHPStan injoignable, ou vendor/ absent ?) ; rien n'est bloqué"
fi
bash "$ROOT/harness/lint-front.sh" "$SORTIE"
exit 0
