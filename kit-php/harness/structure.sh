#!/usr/bin/env bash
# Les gates structurels `verify` puis `architecture`, joués là où l'on est (exit 0 = 🟢, ≠0 = 🔴).
# Partagé par le voyant de l'atelier (atelier/garde.sh) et les hooks (harness/hooks/).
# Les deux ne demandent que PHP (ni Composer, ni vendor/) : joués directement si PHP est là
# (image du kit, agent de l'atelier), sinon par l'image du kit. Ni l'un ni l'autre : refus, jamais
# un contrôle sauté.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
if command -v php >/dev/null; then
  php harness/verify.php; c1=$?
  php harness/architecture.php; c2=$?
elif command -v docker >/dev/null; then
  source harness/ensure-images.sh; ensure_php_image
  dans_image() { docker run --rm -v "$ROOT":/app:ro -w /app "${TODO_PHP_IMAGE:-todo-kit-php:local}" "$@"; }
  dans_image php harness/verify.php; c1=$?
  dans_image php harness/architecture.php; c2=$?
else
  echo "structure: 🔴 ni PHP, ni Docker : les gates verify et architecture ne peuvent pas être joués." >&2
  exit 3
fi
[ "$c1" = 0 ] && [ "$c2" = 0 ]
