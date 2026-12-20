#!/usr/bin/env bash
# Gate `architecture` — même nom de commande dans les trois kits (harness/run-architecture.sh). Fin
# lanceur : les règles A1 à A5 vivent dans harness/architecture.sh (pur bash, sans Docker).
set -euo pipefail
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/architecture.sh" "$@"
