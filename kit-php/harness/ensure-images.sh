#!/usr/bin/env bash
# Construit les images du kit (bases publiques) si elles manquent, prépare la base du harnais et
# fournit les fonctions communes aux gates. Sourcé par les gates. Idempotent.
_kit_root() { cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd; }

# Version mineure de PHP de l'image du kit. Elle doit être celle du site chez l'hébergeur.
KIT_PHP_VERSION="${KIT_PHP_VERSION:-8.3}"
KIT_APP_DB_USER=kit_php_app
KIT_MIG_DB_USER=kit_php_mig

ensure_php_image() {
  local root; root="$(_kit_root)"
  local voulu; voulu="$(docker image inspect -f '{{index .Config.Labels "kit.php"}}' todo-kit-php:local 2>/dev/null || true)"
  [ "$voulu" = "$KIT_PHP_VERSION" ] && return 0
  echo "[kit] build todo-kit-php:local (php:$KIT_PHP_VERSION-cli + pdo_mysql)…" >&2
  docker build -q -t todo-kit-php:local --build-arg PHP_VERSION="$KIT_PHP_VERSION" --label kit.php="$KIT_PHP_VERSION" \
    -f "$root/docker/php.Dockerfile" "$root/docker" >/dev/null
}

ensure_visual_image() {
  local root; root="$(_kit_root)"
  docker image inspect todo-kit-visual:local >/dev/null 2>&1 && return 0
  echo "[kit] build todo-kit-visual:local (node:22-bookworm + Chromium)…" >&2
  docker build -q -t todo-kit-visual:local "$root/harness/visual" >/dev/null
}

# Fichier d'environnement du harnais (droits 600, hors dépôt) : identifiants de la base locale et
# secret du noyau, TIRÉS AU HASARD au premier passage. Rien n'est en dur, rien ne passe en argument.
kit_env_file() {
  local root; root="$(_kit_root)"
  local f="$root/var/harness/kit.env"
  if [ ! -s "$f" ]; then
    mkdir -p "$root/var/harness"
    ( umask 077
      printf 'DB_HOST=127.0.0.1\nDB_PORT=13306\nDB_NAME=todo\nDB_USER=%s\nDB_PASSWORD=%s\nKIT_SECRET=%s\n' \
        "$KIT_APP_DB_USER" "$(openssl rand -hex 24)" "$(openssl rand -hex 32)" > "$f" )
  fi
  # Clé d'instance du second facteur (ADR-003, point 3), ajoutée à un fichier plus ancien qu'elle.
  grep -q '^TODO_MFA_KEY=' "$f" || ( umask 077; printf 'TODO_MFA_KEY=%s\n' "$(openssl rand -hex 32)" >> "$f" )
  printf '%s' "$f"
}

# Compte des MIGRATIONS (seconde barrière, ADR-004, deux comptes) : propriétaire du schéma et
# DEFINER des vues. Fichier 600 hors dépôt, SÉPARÉ de kit.env : il n'est transmis qu'aux outils qui
# migrent ou inspectent la base (kit_php_mig), jamais au serveur du kit.
kit_migrations_env_file() {
  local root; root="$(_kit_root)"
  local f="$root/var/harness/kit-migrations.env"
  if [ ! -s "$f" ]; then
    mkdir -p "$root/var/harness"
    ( umask 077; printf 'DB_MIGRATIONS_USER=%s\nDB_MIGRATIONS_PASSWORD=%s\n' "$KIT_MIG_DB_USER" "$(openssl rand -hex 24)" > "$f" )
  fi
  printf '%s' "$f"
}

# MySQL éphémère de dev (image publique mysql:8.0), en écoute sur 127.0.0.1 seulement, avec DEUX
# comptes sans SUPER (ADR-004 du kit) : `kit_php_mig` détient la base `todo` (et GRANT OPTION sur
# elle seule) ; `kit_php_app`, le login de l'application, n'a AUCUN droit sur la base hors ceux que
# bin/migrate.php lui accorde après chaque migration (les vues et les tables sans propriétaire de
# ligne). Le compte root du conteneur ne sert qu'ici, à créer ces utilisateurs.
ensure_mysql() {
  docker ps --filter name='^todo-mysql$' --format '{{.Names}}' | grep -qx todo-mysql || {
    docker rm -f todo-mysql >/dev/null 2>&1 || true
    docker run -d --name todo-mysql -e MYSQL_ROOT_PASSWORD=root -e MYSQL_DATABASE=todo \
      -p 127.0.0.1:13306:3306 mysql:8.0 --default-authentication-plugin=mysql_native_password >/dev/null
  }
  local i pret=0
  for i in $(seq 1 90); do
    docker exec todo-mysql mysql -uroot -proot -e 'SELECT 1' >/dev/null 2>&1 && { pret=1; break; }
    sleep 1
  done
  [ "$pret" = 1 ] || { echo "[kit] MySQL n'a pas démarré à temps" >&2; return 1; }
  local env mig; env="$(kit_env_file)"; mig="$(kit_migrations_env_file)"
  # Les mots de passe passent par l'entrée standard du client, jamais par un argument. Le REVOKE
  # retire au login applicatif les droits sur toute la base qu'un harnais plus ancien lui donnait.
  ( pw="$(sed -n 's/^DB_PASSWORD=//p' "$env")"; mpw="$(sed -n 's/^DB_MIGRATIONS_PASSWORD=//p' "$mig")"
    printf "CREATE DATABASE IF NOT EXISTS todo CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;\nCREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\nALTER USER '%s'@'%%' IDENTIFIED BY '%s';\nCREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\nALTER USER '%s'@'%%' IDENTIFIED BY '%s';\nGRANT ALL PRIVILEGES ON todo.* TO '%s'@'%%' WITH GRANT OPTION;\n" \
      "$KIT_APP_DB_USER" "$pw" "$KIT_APP_DB_USER" "$pw" "$KIT_MIG_DB_USER" "$mpw" "$KIT_MIG_DB_USER" "$mpw" "$KIT_MIG_DB_USER"
    printf "REVOKE ALL PRIVILEGES ON todo.* FROM '%s'@'%%';\n" "$KIT_APP_DB_USER" ) \
    | docker exec -i todo-mysql mysql -uroot -proot --force >/dev/null 2>&1
  return 0
}

# vendor/ Composer (API Platform, Symfony, Doctrine) : installé dans le dépôt monté, d'après
# composer.lock (versionné : mêmes dépendances partout). Fait sous l'identité de l'utilisateur.
ensure_vendor() {
  local root; root="$(_kit_root)"
  [ -f "$root/vendor/autoload.php" ] && [ "$root/vendor/autoload.php" -nt "$root/composer.lock" ] && return 0
  echo "[kit] composer install (API Platform, Symfony, Doctrine)…" >&2
  mkdir -p "$root/var/composer-cache"
  docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e COMPOSER_CACHE_DIR=/app/var/composer-cache \
    -v "$root":/app -w /app todo-kit-php:local \
    composer install --no-interaction --no-progress >/dev/null 2>&1 && touch "$root/vendor/autoload.php"
}

# node_modules du harnais visuel : installés côté hôte (le montage du repo masque ceux de l'image).
ensure_visual_modules() {
  local root; root="$(_kit_root)"
  [ -d "$root/harness/visual/node_modules/playwright" ] && return 0
  echo "[kit] npm install (harness/visual)…" >&2
  (cd "$root/harness/visual" && npm install >/dev/null 2>&1)
}

# Lance une commande PHP du kit dans son image, connectée à la base du harnais par le login
# applicatif sans privilège. Variables supplémentaires : KIT_RUN_ENV="-e NOM=valeur …".
kit_php() {
  local root; root="$(_kit_root)"
  # shellcheck disable=SC2086
  docker run --rm -i --network host -u "$(id -u):$(id -g)" -e HOME=/tmp -e TZ=UTC \
    --env-file "$(kit_env_file)" ${KIT_RUN_ENV:-} -v "$root":/app -w /app todo-kit-php:local "$@"
}

# Comme kit_php, avec en plus le compte des migrations (deux comptes, ADR-004) : pour les outils
# qui migrent la base ou l'inspectent sans filtre (reset-db, integration, dump-auth todos).
kit_php_mig() { KIT_RUN_ENV="--env-file $(kit_migrations_env_file) ${KIT_RUN_ENV:-}" kit_php "$@"; }

# Base vide puis migrations par l'outil du kit (bin/migrate.php via harness/reset-db.php), par le
# compte des migrations, qui accorde ensuite au login applicatif ses seuls droits.
kit_reset_db() { kit_php_mig php harness/reset-db.php; }

# Sert le kit sur 127.0.0.1:8080 par le serveur intégré de PHP (conteneur `todo-web`), avec
# l'adaptateur HTTP et la persistance demandés, à QUATRE processus (comme un vrai serveur : les
# gates éprouvent des requêtes simultanées). Le cache du noyau est vidé : en mode production
# il n'est jamais recalculé tout seul.
#   kit_serve <apiplatform|vanilla> <cqrs|doctrine> [-e NOM=valeur …]
kit_serve() {
  local root; root="$(_kit_root)"
  local http="$1" persistence="$2"; shift 2
  docker rm -f todo-web >/dev/null 2>&1 || true
  rm -rf "$root/var/cache" "$root/var/pools" "$root/var/sessions" "$root/var/log" "$root/var/doctrine"
  docker run -d --name todo-web --network host -u "$(id -u):$(id -g)" -e HOME=/tmp -e TZ=UTC \
    --env-file "$(kit_env_file)" -e TODO_HTTP="$http" -e TODO_PERSISTENCE="$persistence" \
    -e KIT_REGISTRATION=open -e KIT_LOG_LEVEL=debug -e PHP_CLI_SERVER_WORKERS=4 "$@" \
    -v "$root":/app -w /app todo-kit-php:local \
    php -S 127.0.0.1:8080 -t public harness/dev-router.php >/dev/null
  # On attend le document, pas la sonde de santé : un gate peut vouloir une base injoignable.
  local i
  for i in $(seq 1 60); do
    curl -sf --max-time 5 http://127.0.0.1:8080/ >/dev/null 2>&1 && return 0
    sleep 0.5
  done
  echo "[kit] le serveur ne répond pas sur 127.0.0.1:8080 — journal :" >&2
  docker logs todo-web 2>&1 | tail -20 >&2
  return 1
}
kit_stop() { docker rm -f todo-web >/dev/null 2>&1 || true; }

# --- Protection par personne (ADR-002 du kit) -------------------------------------------------
# OpenBao (moteur transit) : image publique épinglée (celle de kit-actix). Conteneur et port PROPRES
# à kit-php, pour qu'un gate de kit-actix joué en même temps ne le partage ni ne le détruise.
OPENBAO_IMAGE="openbao/openbao:2.4.4@sha256:595c83b42614a4d2b044608e4593c05b019c5db25bc9c185d8fff3ac96c03ddd"
OPENBAO_PORT="${KIT_OPENBAO_PORT:-18210}"
OPENBAO_CONTENEUR=todo-php-openbao
# Jeton racine du mode DEV seulement : conteneur jetable, écoute sur 127.0.0.1. Jamais ailleurs.
OPENBAO_JETON_DEV="jeton-racine-du-mode-dev"
KIT_CLES_DB_USER=kit_php_cles

# --- Identité déléguée (ADR-005 du kit) ----------------------------------------------------
# Keycloak en mode dev : l'image publique épinglée de kit-actix et kit-fastapi. Conteneur et port
# PROPRES à kit-php (todo-keycloak-php, 18182), pour qu'un gate d'un autre kit joué en même temps ne
# le partage ni ne le détruise.
KEYCLOAK_IMAGE="quay.io/keycloak/keycloak:26.4.2@sha256:3617b09bb4b7510a8d8d9b9fc5707399e2d70688dbcc2f8fb013a144829be1b9"
KEYCLOAK_PORT="${KIT_KEYCLOAK_PORT:-18182}"
KEYCLOAK_CONTENEUR=todo-keycloak-php

ensure_openbao() {
  local base="http://127.0.0.1:$OPENBAO_PORT" i
  if ! docker ps --filter name="^$OPENBAO_CONTENEUR\$" --format '{{.Names}}' | grep -qx "$OPENBAO_CONTENEUR"; then
    docker rm -f "$OPENBAO_CONTENEUR" >/dev/null 2>&1 || true
    # Un conteneur `--rm` arrêté garde son nom tant que Docker ne l'a pas retiré (asynchrone) :
    # attendre que le nom soit libre, sinon `docker run --name` échoue en conflit (machine chargée).
    local _i; for _i in $(seq 1 60); do docker ps -aq --filter name="^$OPENBAO_CONTENEUR\$" | grep -q . || break; sleep 0.5; done
    docker run -d --rm --name "$OPENBAO_CONTENEUR" --cap-add IPC_LOCK -p "127.0.0.1:$OPENBAO_PORT:8200" \
      -v "$(_kit_root)/harness/openbao/audit.hcl":/openbao/config/audit.hcl:ro "$OPENBAO_IMAGE" \
      server -dev -dev-root-token-id="$OPENBAO_JETON_DEV" -dev-listen-address=0.0.0.0:8200 \
      -config=/openbao/config/audit.hcl >/dev/null
  fi
  for i in $(seq 1 60); do
    curl -sf "$base/v1/sys/health" >/dev/null 2>&1 && break
    sleep 0.5
  done
  curl -sf "$base/v1/sys/health" >/dev/null 2>&1 || { echo "[kit] OpenBao n'a pas démarré à temps" >&2; return 1; }
  # Idempotent : 400 si transit est déjà monté.
  curl -s -o /dev/null -H "X-Vault-Token: $OPENBAO_JETON_DEV" -X POST "$base/v1/sys/mounts/transit" -d '{"type":"transit"}'
  curl -sf -o /dev/null -H "X-Vault-Token: $OPENBAO_JETON_DEV" -X POST "$base/v1/transit/keys/kit-php"
  # Clé d'index aveugle du courriel (type hmac, comme harness/secrets/importer-cle.py la pose).
  curl -sf -o /dev/null -H "X-Vault-Token: $OPENBAO_JETON_DEV" -X POST "$base/v1/transit/keys/kit-php-index" -d '{"type":"hmac","key_size":32}'
}

# Outils de la clé maîtresse (age, sops, python3-cryptography, jq) : mêmes outils que kit-actix.
ensure_secrets_image() {
  local root; root="$(_kit_root)"
  docker image inspect todo-kit-secrets:local >/dev/null 2>&1 && return 0
  docker build -q -t todo-kit-secrets:local "$root/harness/secrets" >/dev/null
}

# Coffre de clés : base SÉPARÉE (`todo_cles`) et son propre login sans privilège, qui ne voit pas
# la base métier (et réciproquement). Identifiants tirés au hasard, fichier 600 hors dépôt.
kit_cles_env_file() {
  local root; root="$(_kit_root)"
  local f="$root/var/harness/cles.env"
  if [ ! -s "$f" ]; then
    mkdir -p "$root/var/harness"
    ( umask 077
      printf 'CLES_DB_HOST=127.0.0.1\nCLES_DB_PORT=13306\nCLES_DB_NAME=todo_cles\nCLES_DB_USER=%s\nCLES_DB_PASSWORD=%s\n' \
        "$KIT_CLES_DB_USER" "$(openssl rand -hex 24)" > "$f" )
  fi
  printf '%s' "$f"
}

ensure_cles_db() {
  ensure_mysql || return 1
  local env; env="$(kit_cles_env_file)"
  ( pw="$(sed -n 's/^CLES_DB_PASSWORD=//p' "$env")"
    printf "CREATE DATABASE IF NOT EXISTS todo_cles CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;\nCREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\nALTER USER '%s'@'%%' IDENTIFIED BY '%s';\nGRANT ALL PRIVILEGES ON todo_cles.* TO '%s'@'%%';\nFLUSH PRIVILEGES;\n" \
      "$KIT_CLES_DB_USER" "$pw" "$KIT_CLES_DB_USER" "$pw" "$KIT_CLES_DB_USER" ) \
    | docker exec -i todo-mysql mysql -uroot -proot >/dev/null 2>&1
}

# Coffre vide puis son schéma (database/cles/), par le login du coffre.
kit_reset_cles_db() {
  KIT_RUN_ENV="--env-file $(kit_cles_env_file) ${KIT_RUN_ENV:-}" kit_php php harness/reset-db.php --coffre
}
