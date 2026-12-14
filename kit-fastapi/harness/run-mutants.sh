#!/usr/bin/env bash
# Gate `mutants` : mutants déclarés (tests/mutants/catalogue.toml), joués sur une copie du dépôt.
# Bloquant : rouge si un mutant survit sans être déclaré, si un survivant déclaré est tué, si un mutant
# est orphelin ou une sélection invalide. Rapport : harness/rapports/mutants/rapport.md.
# MUTANTS_BASE=<commit> ne joue que les mutants dont le fichier a changé depuis ce commit.
# Décision : skills/ADR-mutants-declares.md (dépôt Foyer).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image
exec python3 "$ROOT/harness/mutants.py" --racine "$ROOT" --image "${MUTANTS_IMAGE:-todo-kit-fastapi:local}" \
  ${MUTANTS_BASE:+--base "$MUTANTS_BASE"} "$@"
