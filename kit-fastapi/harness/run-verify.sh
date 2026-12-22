#!/usr/bin/env bash
# Gate `verify` / `plancher` — via Docker (base publique).
# verify.py compare, opération servie par opération servie, la forme du contrat écrit en conception
# (openapi/todos.openapi.json) à celle du spec que l'app génère (C1), et écrit les opérations pas
# encore servies dans harness/rapports/contrat/a-servir.txt : seul ce dossier est monté en écriture.
# CONTRAT_COMPLET=1 rend cette liste bloquante (avant la promotion).
# Le contrat ne se régénère jamais depuis le code : un écart se corrige dans le code, ou se décide
# et s'écrit à la main dans openapi/todos.openapi.json (puis : cd frontend-todos && npm run gen:api).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image
mkdir -p "$ROOT/harness/rapports/contrat"
exec docker run --rm -u "$(id -u):$(id -g)" -v "$ROOT":/app:ro -v "$ROOT/harness/rapports/contrat":/app/harness/rapports/contrat \
  -w /app -e PYTHONPATH=/app -e PYTHONDONTWRITEBYTECODE=1 -e CONTRAT_COMPLET="${CONTRAT_COMPLET:-0}" todo-kit-fastapi:local \
  python harness/verify.py
