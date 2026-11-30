#!/usr/bin/env bash
# Gate `agents` : serveur MCP et workflow LangGraph rejoués sur un modèle simulé, conteneur SANS
# RÉSEAU (aucun fournisseur, aucun jeton). Cf. skills/agents-workflows.md et docs/adr/ADR-002.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_agents_image
exec docker run --rm --network none -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app \
  todo-kit-fastapi-agents:local python -m pytest -p no:cacheprovider tests/agents -q "$@"
