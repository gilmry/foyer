#!/usr/bin/env bash
# Gate `verify` / `plancher` — via Docker (base publique).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image
# verify.py compare la forme du contrat écrit en conception à celle du spec que l'app génère (C1).
# Le contrat ne se régénère jamais depuis le code : un écart se corrige dans le code, ou se décide
# et s'écrit à la main dans openapi/todos.openapi.json (puis : cd frontend-todos && npm run gen:api).
exec docker run --rm -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app todo-kit-fastapi:local \
  python harness/verify.py
