#!/usr/bin/env bash
# Gate `unit` + `bdd` (domaine + application), sans DB — cargo test via Docker (base publique).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Tests des lectures du harnais en bibliothèque standard (tests/harness/, unittest) : sur le poste,
# python3 -I, comme les règles R1 et P1 du gate `verify`.
for t in "$ROOT"/tests/harness/test_*.py; do
  python3 -I -B "$t" 2>&1 | tail -1 | grep -qx OK || { python3 -I -B "$t"; echo "unit: 🔴 $(basename "$t")"; exit 1; }
done
source "$ROOT/harness/ensure-images.sh"; ensure_rust_image
exec docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" \
  todo-kit-rust:local cargo test --quiet --lib --test application --test identity --test personne --test protection --test second_facteur --test contrat
