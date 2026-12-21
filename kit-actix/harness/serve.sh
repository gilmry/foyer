#!/usr/bin/env bash
# Démarre PostgreSQL + le serveur actix (API + front statique) sur :8080, base vide puis migrations
# jouées par le serveur à son démarrage (TODO_MIGRER=1).
# Écrit l'ID du conteneur web sur stdout. Utilisé par run-visual.sh et run-demo.sh.
# Harnais local en http : inscription ouverte (les gates créent leur compte), cookies de
# développement (sans `Secure` ni préfixe `__Host-`). Le mode production est prouvé par e2e-smoke.
# Second facteur exigé (ADR-009) : clé d'instance TODO_MFA_KEY tirée à chaque démarrage, passée par
# l'environnement (jamais en argument) ; les comptes du harnais s'enrôlent à leur première connexion.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_rust_image; ensure_postgres

docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" todo-kit-rust:local cargo build --quiet --bin server >&2
reset_schema
TODO_MFA_KEY="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"; export TODO_MFA_KEY

cid=$(docker run -d --rm --network host -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" \
  "${DB_ENV[@]}" \
  -e HTTP_HOST=127.0.0.1 -e HTTP_PORT=8080 -e TODO_MIGRER=1 -e TODO_PERSISTENCE="${TODO_PERSISTENCE:-cqrs}" -e TODO_HTTP="${TODO_HTTP:-actix}" \
  -e TODO_REGISTRATION=open -e TODO_ENV=development -e TODO_MFA_KEY \
  todo-kit-rust:local ./target/debug/server)
for i in $(seq 1 40); do curl -sf http://127.0.0.1:8080/api/health >/dev/null 2>&1 && break; sleep 0.5; done
echo "$cid"
