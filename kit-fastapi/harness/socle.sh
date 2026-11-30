#!/usr/bin/env bash
# Socle du kit (pilote/ADR-evolution-des-kits.md, foyer#70) : les fichiers de socle.txt sont
# remplacés en bloc à la mise à jour du kit, le projet dérivé ne les modifie pas. socle.sha256
# garde leur empreinte, telle que le kit les livre ; la règle K1 du gate `verify` la vérifie.
#
#   bash harness/socle.sh               vérifie (exit 0 = 🟢, ≠0 = 🔴), comme K1
#   bash harness/socle.sh --regenerer   dans le KIT seulement, après avoir changé un fichier du
#                                       socle : réécrit socle.sha256 (le dire dans EVOLUTIONS.md)
#
# Dans un projet dérivé, régénérer revient à faire taire le signal : un fichier du socle que le
# projet doit modifier sort de socle.txt par ADR du projet, et sa ligne quitte socle.sha256.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
liste() { grep -vE '^[[:space:]]*(#|$)' socle.txt; }
case "${1:-}" in
  --regenerer)
    liste | xargs sha256sum > socle.sha256
    echo "socle: socle.sha256 réécrit ($(wc -l < socle.sha256) fichier(s))."
    ;;
  "")
    [ -f socle.sha256 ] || { echo "socle: 🔴 socle.sha256 absent (bash harness/socle.sh --regenerer, dans le kit)"; exit 1; }
    diff <(liste | sort) <(awk '{print $2}' socle.sha256 | sort) >/dev/null \
      || { echo "socle: 🔴 socle.txt et socle.sha256 ne listent pas les mêmes fichiers"; exit 1; }
    if sha256sum --quiet -c socle.sha256; then echo "socle: 🟢 fichiers du socle intacts."; else
      echo "socle: 🔴 fichier du socle modifié : le rendre au kit, ou le sortir du socle par ADR du projet."; exit 1; fi
    ;;
  *) echo "usage : bash harness/socle.sh [--regenerer]" >&2; exit 2 ;;
esac
