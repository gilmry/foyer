#!/usr/bin/env bash
# Construit l'image Python (base publique) et lance PostgreSQL si absents. Sourcé par les gates.
_kit_root() { cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd; }

# Port hôte de PostgreSQL ; à déplacer si un autre projet occupe 15432 (KIT_PG_PORT=25432).
KIT_PG_PORT="${KIT_PG_PORT:-15432}"

# L'image porte l'empreinte du verrou : elle est reconstruite dès que les dépendances changent.
ensure_py_image() {
  local root verrou; root="$(_kit_root)"
  verrou="$(sha256sum "$root/requirements-dev.lock" | cut -c1-16)"
  [ "$(docker image inspect -f '{{ index .Config.Labels "kit.verrou" }}' todo-kit-fastapi:local 2>/dev/null)" = "$verrou" ] && return 0
  echo "[kit] build todo-kit-fastapi:local (python:3.12-slim-bookworm + dépendances verrouillées)…" >&2
  docker build -q --build-arg VERROU="$verrou" -t todo-kit-fastapi:local -f "$root/docker/py.Dockerfile" "$root" >/dev/null
}

# Image du gate `agents` (SDK MCP, LangGraph), reconstruite quand son verrou change.
ensure_agents_image() {
  local root verrou; root="$(_kit_root)"
  verrou="$(sha256sum "$root/requirements-agents.lock" | cut -c1-16)"
  [ "$(docker image inspect -f '{{ index .Config.Labels "kit.verrou" }}' todo-kit-fastapi-agents:local 2>/dev/null)" = "$verrou" ] && return 0
  echo "[kit] build todo-kit-fastapi-agents:local (image du kit + SDK MCP et LangGraph)…" >&2
  docker build -q --build-arg VERROU="$verrou" -t todo-kit-fastapi-agents:local -f "$root/docker/agents.Dockerfile" "$root" >/dev/null
}

# Port publié sur 127.0.0.1 seulement : le mot de passe de dev ne sort pas de la machine.
# Conteneur PARTAGÉ avec les autres kits de la famille : on ne le recrée ni ne le supprime.
ensure_postgres() {
  docker ps --filter name=todo-postgres --format '{{.Names}}' | grep -qx todo-postgres || \
    docker run -d --name todo-postgres -e POSTGRES_DB=todo -e POSTGRES_USER=todo \
      -e POSTGRES_PASSWORD=todo -p "127.0.0.1:$KIT_PG_PORT:5432" postgres:16 >/dev/null
  local i
  for i in $(seq 1 60); do
    docker exec todo-postgres pg_isready -U todo -d todo >/dev/null 2>&1 && return 0
    sleep 1
  done
  echo "[kit] PostgreSQL n'a pas démarré à temps" >&2; return 1
}

# Login applicatif SANS PRIVILÈGE, celui d'un PostgreSQL géré par un hébergeur : propriétaire de sa
# base, ni superutilisateur, ni BYPASSRLS, ni créateur de rôles ou de bases. TOUS les gates s'y
# connectent ; le superutilisateur `todo` de l'image ne sert qu'à poser ce login et sa base.
# Le conteneur est partagé avec les autres kits : chacun a son rôle et sa base, à son nom.
KIT_DB=kit_fastapi_app
DB_ENV=(-e DB_HOST=127.0.0.1 -e DB_PORT="$KIT_PG_PORT" -e DB_NAME="$KIT_DB" -e DB_USER="$KIT_DB" -e DB_PASSWORD="$KIT_DB")
_psql_admin() { docker exec -i todo-postgres psql -U todo -d todo -q -v ON_ERROR_STOP=1 "$@" >/dev/null; }
# Requête jouée par le login applicatif lui-même (lecture des tables pour les vérifications).
kit_sql() { docker exec todo-postgres psql -U "$KIT_DB" -d "$KIT_DB" -tAc "$1"; }

# Le login et sa base, créés s'ils manquent (idempotent).
ensure_app_db() {
  _psql_admin <<SQL
DO \$\$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$KIT_DB') THEN
    CREATE ROLE $KIT_DB LOGIN PASSWORD '$KIT_DB' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
  END IF;
END \$\$;
SELECT 'CREATE DATABASE $KIT_DB OWNER $KIT_DB' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '$KIT_DB')\gexec
SQL
}

# Base VIDE appartenant au login applicatif (seule la base de CE kit est recréée). Le schéma y est
# posé par l'outil de migration (`python -m app.migrate up`), jamais par un psql du harnais.
reset_schema() {
  ensure_app_db
  _psql_admin <<SQL
DROP DATABASE IF EXISTS $KIT_DB WITH (FORCE);
CREATE DATABASE $KIT_DB OWNER $KIT_DB;
SQL
}

# Valeur imprévisible, tirée à chaque exécution : aucun mot de passe ni clé en dur dans le harnais.
kit_alea() { head -c "${1:-24}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

# Exécute une commande Python du kit dans l'image, connectée à la base par le login sans privilège.
kit_py() {
  local root; root="$(_kit_root)"
  docker run --rm -i --network host -v "$root":/app -w /app -e PYTHONPATH=/app "${DB_ENV[@]}" \
    todo-kit-fastapi:local "$@"
}

ensure_visual_modules() {
  local root; root="$(_kit_root)"
  [ -d "$root/harness/visual/node_modules/playwright" ] && return 0
  echo "[kit] npm install (harness/visual)…" >&2
  (cd "$root/harness/visual" && npm install >/dev/null 2>&1)
}

ensure_visual_image() {
  local root; root="$(_kit_root)"
  docker image inspect todo-kit-visual:local >/dev/null 2>&1 && return 0
  echo "[kit] build todo-kit-visual:local (node:22-bookworm + Chromium)…" >&2
  docker build -q -t todo-kit-visual:local "$root/harness/visual" >/dev/null
}

# --- Protection par personne (ADR-005) ---
# OpenBao en MODE DEV (état en mémoire, perdu à l'arrêt, jeton racine fixe), épinglé par empreinte :
# réservé aux gates. La cible est un serveur scellé et l'accès AppRole de l'application (ADR-005 §3).
# Conteneur et port propres à ce kit : les gates d'un autre kit peuvent arrêter le leur.
# Fournisseur OpenID Connect du gate `oidc` (ADR-006) : Keycloak en mode dev, même empreinte que
# kit-actix ; port à lui (kit-actix prend 18180).
KEYCLOAK_IMAGE="quay.io/keycloak/keycloak:26.4.2@sha256:3617b09bb4b7510a8d8d9b9fc5707399e2d70688dbcc2f8fb013a144829be1b9"
KEYCLOAK_PORT="${KEYCLOAK_PORT:-18181}"

OPENBAO_IMAGE="openbao/openbao:2.4.4@sha256:595c83b42614a4d2b044608e4593c05b019c5db25bc9c185d8fff3ac96c03ddd"
OPENBAO_NOM=todo-openbao-fastapi
OPENBAO_PORT="${KIT_OPENBAO_PORT:-18202}"
OPENBAO_JETON_DEV="jeton-racine-du-mode-dev"
OPENBAO_ENV=(-e OPENBAO_ADDR="http://127.0.0.1:$OPENBAO_PORT" -e OPENBAO_JETON="$OPENBAO_JETON_DEV")

# Démarre OpenBao (mode dev), monte transit et crée la clé `kit-fastapi` ; idempotent.
ensure_openbao() {
  local base="http://127.0.0.1:$OPENBAO_PORT" i
  if ! docker ps --filter name="$OPENBAO_NOM" --format '{{.Names}}' | grep -qx "$OPENBAO_NOM"; then
    # Un conteneur `--rm` arrêté garde son nom jusqu'à sa suppression, asynchrone : l'attendre.
    for i in $(seq 1 40); do
      docker ps -a --filter name="$OPENBAO_NOM" --format '{{.Names}}' | grep -qx "$OPENBAO_NOM" || break
      sleep 0.5
    done
    docker run -d --rm --name "$OPENBAO_NOM" --cap-add IPC_LOCK -p "127.0.0.1:$OPENBAO_PORT:8200" "$OPENBAO_IMAGE" \
      server -dev -dev-root-token-id="$OPENBAO_JETON_DEV" -dev-listen-address=0.0.0.0:8200 >/dev/null
  fi
  for i in $(seq 1 60); do curl -sf "$base/v1/sys/health" >/dev/null 2>&1 && break; sleep 0.5; done
  curl -sf "$base/v1/sys/health" >/dev/null 2>&1 || { echo "[kit] OpenBao n'a pas démarré à temps" >&2; return 1; }
  curl -s -o /dev/null -H "X-Vault-Token: $OPENBAO_JETON_DEV" -X POST "$base/v1/sys/mounts/transit" -d '{"type":"transit"}'
  curl -sf -o /dev/null -H "X-Vault-Token: $OPENBAO_JETON_DEV" -X POST "$base/v1/transit/keys/kit-fastapi"
  # Clé de l'index aveugle du courriel (ADR-005 §9) : type hmac, elle ne sort jamais du transit.
  curl -sf -o /dev/null -H "X-Vault-Token: $OPENBAO_JETON_DEV" -X POST "$base/v1/transit/keys/kit-fastapi-index" \
    -d '{"type":"hmac","key_size":32}'
}
arreter_openbao() { docker stop "$OPENBAO_NOM" >/dev/null 2>&1 || true; }

# Outils de la clé maîtresse et du coffre serveur (sops, age, import BYOK) : image construite depuis
# harness/secrets/Dockerfile, les mêmes outils que kit-actix et kit-php.
ensure_secrets_image() {
  local root; root="$(_kit_root)"
  docker image inspect todo-kit-secrets:local >/dev/null 2>&1 && return 0
  docker build -q -t todo-kit-secrets:local "$root/harness/secrets" >/dev/null
}

# Le coffre de clés : une base SÉPARÉE de la base métier, au même login sans privilège, vide.
KIT_DB_CLES=kit_fastapi_cles
CLES_ENV=(-e CLES_DATABASE_URL="postgresql://$KIT_DB:$KIT_DB@127.0.0.1:$KIT_PG_PORT/$KIT_DB_CLES")
reset_cles() {
  ensure_app_db
  _psql_admin <<SQL
DROP DATABASE IF EXISTS $KIT_DB_CLES WITH (FORCE);
CREATE DATABASE $KIT_DB_CLES OWNER $KIT_DB;
SQL
}
cles_sql() { docker exec todo-postgres psql -U "$KIT_DB" -d "$KIT_DB_CLES" -tAc "$1"; }
