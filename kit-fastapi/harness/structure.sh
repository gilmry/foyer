#!/usr/bin/env bash
# Les gates structurels `verify` puis `architecture`, joués là où l'on est (exit 0 = 🟢, ≠0 = 🔴).
# Partagé par le voyant de l'atelier (atelier/garde.sh) et les hooks (harness/hooks/).
#
#   verify.py importe l'application (C1 : contrat committé == contrat réel) : il lui faut les
#   dépendances du kit. Présentes (image du kit, agent de l'atelier) : joué directement. Absentes :
#   par Docker (harness/run-verify.sh). Ni l'un ni l'autre : refus, jamais un contrôle sauté.
#   architecture.py n'a besoin que de Python 3 ; à défaut, par l'image du kit.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export PYTHONDONTWRITEBYTECODE=1   # aucun __pycache__ : il passerait pour une modification du domaine

dans_image() { docker run --rm -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app todo-kit-fastapi:local "$@"; }

c1=0
if command -v python3 >/dev/null && python3 -c "import fastapi" 2>/dev/null; then
  PYTHONPATH="$ROOT" python3 harness/verify.py || c1=$?
elif command -v docker >/dev/null; then
  bash harness/run-verify.sh || c1=$?
else
  echo "structure: 🔴 ni les dépendances du kit, ni Docker : le gate verify ne peut pas être joué." >&2
  c1=3
fi

c2=0
if command -v python3 >/dev/null; then
  python3 harness/architecture.py || c2=$?
elif command -v docker >/dev/null; then
  source harness/ensure-images.sh; ensure_py_image
  dans_image python harness/architecture.py || c2=$?
else
  echo "structure: 🔴 ni Python, ni Docker : le gate architecture ne peut pas être joué." >&2
  c2=3
fi

[ "$c1" = 0 ] && [ "$c2" = 0 ]
