#!/usr/bin/env bash
# Lint (foyer#56) : rapport d'EXIGENCE DE JALON (skills/gates.md), jamais bloquant ; trié en gate
# review au seuil du niveau CyFun visé. clippy, analyseur de l'écosystème Rust
# (tools/gates/ADR-outillage.md), dans l'image du kit (+ clippy, docker/lint.Dockerfile), avec les
# volumes de compilation des gates. clippy ne produit pas de SARIF (format imposé) : son rapport
# est le JSON de cargo, écart nommé. Rapport : harness/rapports/lint/clippy.json.
# Îlots Svelte : ESLint, par harness/lint-front.sh (foyer#85), SARIF dans le même dossier.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/lint"
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
source "$ROOT/harness/ensure-images.sh" && ensure_rust_image
docker image inspect todo-kit-rust-lint:local >/dev/null 2>&1 \
  || docker build -q -t todo-kit-rust-lint:local -f "$ROOT/docker/lint.Dockerfile" "$ROOT/docker" >/dev/null
docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" todo-kit-rust-lint:local \
  cargo clippy --quiet --all-targets --message-format json > "$SORTIE/clippy.json" 2>/dev/null
if [ -s "$SORTIE/clippy.json" ]; then
  n="$(grep -c '"reason":"compiler-message"' "$SORTIE/clippy.json" || true)"
  echo "lint (jalon, non bloquant) : ${n:-0} constat(s) de clippy — harness/rapports/lint/clippy.json, à trier en gate review"
else
  echo "lint (jalon) : ⚠ rapport non produit (compilation impossible ?) ; rien n'est bloqué"
fi
bash "$ROOT/harness/lint-front.sh" "$SORTIE"
exit 0
