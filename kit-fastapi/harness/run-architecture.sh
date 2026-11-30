#!/usr/bin/env bash
# Gate `architecture` — sens des dépendances entre couches, via Docker (base publique).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image
exec docker run --rm -v "$ROOT":/app:ro -w /app -e PYTHONDONTWRITEBYTECODE=1 todo-kit-fastapi:local \
  python harness/architecture.py
