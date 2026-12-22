#!/usr/bin/env bash
# Gate `verify` / `plancher` — via Docker (pas de PHP local requis) : harness/verify.php (G1, G2, H1,
# C1 présence, D1, K1), puis harness/verify_c1_p1.py sur le poste (C1 par opération servie de
# l'adaptateur vanilla, en identité interne et déléguée, et règles de sécurité du contrat ; P1, armée dans un projet dérivé).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_php_image
IMAGE="${TODO_PHP_IMAGE:-todo-kit-php:local}"
docker run --rm -u "$(id -u):$(id -g)" -v "$ROOT":/app -w /app "$IMAGE" php /app/harness/verify.php
SERVI="$(mktemp)"; SERVI_OIDC="$(mktemp)"; trap 'rm -f "$SERVI" "$SERVI_OIDC"' EXIT
docker run --rm --network none -u "$(id -u):$(id -g)" -v "$ROOT":/app:ro -w /app "$IMAGE" \
  php -r 'require "src/bootstrap.php"; echo json_encode(TodoApp\Application::openapiServi());' > "$SERVI" || true
docker run --rm --network none -u "$(id -u):$(id -g)" -v "$ROOT":/app:ro -w /app "$IMAGE" \
  php -r 'require "src/bootstrap.php"; echo json_encode(TodoApp\Application::openapiServi(true));' > "$SERVI_OIDC" || true
python3 -I "$ROOT/harness/verify_c1_p1.py" "$SERVI" "$SERVI_OIDC"
