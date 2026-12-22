#!/usr/bin/env bash
# Gate `mutants` : mutants déclarés (tests/mutants/catalogue.toml), joués sur une copie du dépôt.
# Bloquant : rouge si un mutant survit sans être déclaré, si un survivant déclaré est tué, si un mutant
# est orphelin ou une sélection invalide. Rapport : harness/rapports/mutants/rapport.md.
# MUTANTS_BASE=<commit> ne joue que les mutants dont le fichier a changé depuis ce commit.
# Juge : le PHPUnit du kit (harness/.phpunit.phar) dans l'image du kit, sans réseau.
# Décision : skills/ADR-mutants-declares.md (dépôt Foyer).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_php_image
exec python3 -I "$ROOT/harness/mutants.py" --racine "$ROOT" --image "${MUTANTS_IMAGE:-todo-kit-php:local}" \
  ${MUTANTS_BASE:+--base "$MUTANTS_BASE"} "$@"
