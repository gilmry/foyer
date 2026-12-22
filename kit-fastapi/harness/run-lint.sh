#!/usr/bin/env bash
# Lint (foyer#56) : rapport d'EXIGENCE DE JALON (skills/gates.md), jamais bloquant ; trié en gate
# review au seuil du niveau CyFun visé. Ruff, analyseur de l'écosystème Python
# (tools/gates/ADR-outillage.md), par son image officielle épinglée : rien à installer.
# Rapport SARIF (format imposé pour les findings) : harness/rapports/lint/ruff.sarif.
# Îlots Svelte : ESLint, par harness/lint-front.sh (foyer#85), SARIF dans le même dossier.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUFF="${LINT_RUFF:-ghcr.io/astral-sh/ruff:0.17.6@sha256:2671e9bf3e50c24a88e731f209f9bf01c0360da6857ae36bca680b222efc3528}"
SORTIE="$ROOT/harness/rapports/lint"
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
docker run --rm -u "$(id -u):$(id -g)" -v "$ROOT":/src:ro -v "$SORTIE":/out -w /src "$RUFF" \
  check --no-cache --exit-zero --output-format sarif --output-file /out/ruff.sarif app harness tests >/dev/null 2>&1
if [ -s "$SORTIE/ruff.sarif" ]; then
  n="$(grep -o '"ruleId"' "$SORTIE/ruff.sarif" | wc -l | tr -d ' ')"
  echo "lint (jalon, non bloquant) : $n constat(s) de ruff — harness/rapports/lint/ruff.sarif, à trier en gate review"
else
  echo "lint (jalon) : ⚠ rapport non produit (image de ruff injoignable ?) ; rien n'est bloqué"
fi
bash "$ROOT/harness/lint-front.sh" "$SORTIE"
exit 0
