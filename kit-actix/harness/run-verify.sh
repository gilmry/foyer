#!/usr/bin/env bash
# Gate `verify` — même nom de commande dans les trois kits (harness/run-verify.sh). Fin lanceur :
# les règles vivent dans harness/verify.sh (pur bash et fichiers, sans Docker).
set -euo pipefail
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/verify.sh" "$@"
