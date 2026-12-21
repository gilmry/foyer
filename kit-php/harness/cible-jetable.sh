#!/usr/bin/env bash
# Cible JETABLE et ISOLÉE des contrôles dynamiques (fuzz, DAST). Sourcée, jamais exécutée.
# Un réseau Docker INTERNE, sa propre base MySQL (login applicatif sans privilège global), le
# kit servi par le serveur intégré de PHP sous l'alias `cible:8080` (même contrôleur frontal que
# sur l'hébergeur), aucun port publié : ni la cible ni l'outil ne joignent l'extérieur, et la base
# partagée des gates (`todo-mysql`) n'est pas touchée. Le code est monté en lecture seule ; `var/`
# est un tmpfs. Les secrets passent par un fichier d'environnement (droits 600), jamais en argument.
# Seconde barrière (ADR-004) en mode UN compte, comme le site déployé : le login de la cible migre
# et sert ; la vue `todos` filtre toujours ce que le fuzz et le DAST demandent.
#   cible_demarrer <nom> <apiplatform|vanilla> <dossier des journaux>  → écrit $CIBLE_JETON, 0 si prête ;
#                    écrit aussi <dossier>/contrat-servi.json : le contrat RÉDUIT aux opérations que
#                    l'adaptateur sert (harness/contrat_servi.py, qui y joue C1 par opération servie)
#   cible_nettoyer                                                      → retire conteneurs et réseau
# Le journal de la cible (`docker logs <nom>-cible`) porte une ligne « [cible] <code> <méthode> <chemin> »
# par réponse (harness/cible-router.php).
CIBLE_MYSQL="mysql:8.0@sha256:7dcddc01f13bab2f15cde676d44d01f61fc9f99fe7785e86196dfc07d358ae2b"
CIBLE_ID=""
CIBLE_ENV=""
cible_nettoyer() {
  [ -n "$CIBLE_ID" ] || return 0
  docker rm -f "$CIBLE_ID-cible" "$CIBLE_ID-db" >/dev/null 2>&1; docker network rm "$CIBLE_ID" >/dev/null 2>&1
  [ -z "$CIBLE_ENV" ] || rm -f "$CIBLE_ENV"
  return 0
}
cible_demarrer() {
  local http="$2" d="$3" i pret=0 mdp_root mdp_app
  cible_nettoyer; CIBLE_ID="$1"; CIBLE_JETON=""
  mdp_root="$(openssl rand -hex 16)"; mdp_app="$(openssl rand -hex 16)"
  CIBLE_ENV="$(mktemp)"; chmod 600 "$CIBLE_ENV"
  printf 'DB_HOST=db\nDB_PORT=3306\nDB_NAME=jetable\nDB_USER=jetable_app\nDB_PASSWORD=%s\nKIT_SECRET=%s\nTODO_MFA_KEY=%s\nKIT_PUBLIC_URL=http://cible:8080\nKIT_REGISTRATION=open\nKIT_VAR_DIR=/app/var\nTODO_HTTP=%s\nTODO_PERSISTENCE=%s\nPHP_CLI_SERVER_WORKERS=4\nTZ=UTC\n' \
    "$mdp_app" "$(openssl rand -hex 32)" "$(openssl rand -hex 32)" "$http" "${TODO_PERSISTENCE:-cqrs}" > "$CIBLE_ENV"
  docker network create --internal "$CIBLE_ID" >/dev/null || return 1
  docker run -d --name "$CIBLE_ID-db" --network "$CIBLE_ID" --network-alias db --tmpfs /var/lib/mysql \
    --env-file <(printf 'MYSQL_ROOT_PASSWORD=%s\nMYSQL_DATABASE=jetable\n' "$mdp_root") "$CIBLE_MYSQL" --default-authentication-plugin=mysql_native_password >/dev/null || return 1
  # Par TCP, pas par le socket : pendant son initialisation, l'image fait tourner un serveur
  # temporaire sans réseau, qui répond au socket puis s'arrête ; la cible, elle, vient par TCP.
  for i in $(seq 1 180); do
    docker exec "$CIBLE_ID-db" sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -h127.0.0.1 -uroot -e "SELECT 1"' >/dev/null 2>&1 && { pret=1; break; }
    sleep 1
  done
  [ "$pret" = 1 ] || { docker logs "$CIBLE_ID-db" > "$d/db.txt" 2>&1; return 1; }
  printf "CREATE USER 'jetable_app'@'%%' IDENTIFIED BY '%s';\nGRANT ALL PRIVILEGES ON jetable.* TO 'jetable_app'@'%%';\n" "$mdp_app" \
    | docker exec -i "$CIBLE_ID-db" sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot' >/dev/null 2>&1 || return 1
  mkdir -p "$ROOT/var"   # point de montage du tmpfs (le code est monté en lecture seule)
  docker run -d --name "$CIBLE_ID-cible" --network "$CIBLE_ID" --network-alias cible --env-file "$CIBLE_ENV" \
    -v "$ROOT":/app:ro --tmpfs /app/var -w /app todo-kit-php:local \
    php -S 0.0.0.0:8080 -t public harness/cible-router.php >/dev/null || return 1
  docker exec "$CIBLE_ID-cible" php bin/migrate.php up >/dev/null 2>"$d/migration.txt" || return 1
  # Un compte et son jeton porteur, par l'outil du kit (le seul chemin commun aux deux adaptateurs :
  # vanilla n'a ni inscription ni émission de jeton). Le mot de passe passe par l'entrée standard.
  openssl rand -hex 16 | docker exec -i "$CIBLE_ID-cible" php bin/account.php create sonde@exemple.test >/dev/null 2>"$d/compte.txt" || return 1
  CIBLE_JETON="$(docker exec "$CIBLE_ID-cible" php bin/account.php token sonde@exemple.test 2>>"$d/compte.txt" | tail -1)"
  for i in $(seq 1 60); do
    docker exec "$CIBLE_ID-cible" php -r 'exit(@file_get_contents("http://127.0.0.1:8080/api/health") === false ? 1 : 0);' && break
    sleep 0.5
  done
  [ -n "$CIBLE_JETON" ] || { docker logs "$CIBLE_ID-cible" > "$d/cible.txt" 2>&1; return 1; }
  # Le spec que l'adaptateur SERT, relevé sur lui-même, puis le contrat réduit à ces opérations
  # (harness/contrat_servi.py, qui y joue aussi C1 par opération servie) : $d/contrat-servi.json.
  if [ "$http" = vanilla ]; then
    docker exec "$CIBLE_ID-cible" php -r 'require "src/bootstrap.php"; echo json_encode(TodoApp\Application::openapiServi());' \
      > "$d/servi.json" 2>"$d/contrat-servi.txt" || return 1
  else
    # Le jeton passe par l'entrée standard, jamais en argument.
    printf '%s' "$CIBLE_JETON" | docker exec -i "$CIBLE_ID-cible" php -r '
      $j = trim(stream_get_contents(STDIN));
      $c = stream_context_create(["http" => ["header" => "Authorization: Bearer $j\r\nAccept: application/vnd.openapi+json", "ignore_errors" => true]]);
      $s = file_get_contents("http://127.0.0.1:8080/api/docs.jsonopenapi", false, $c);
      if ($s === false || !str_contains($http_response_header[0] ?? "", " 200")) { fwrite(STDERR, "documentation OpenAPI injoignable\n"); exit(1); }
      echo $s;' > "$d/servi.json" 2>"$d/contrat-servi.txt" || return 1
  fi
  python3 -I "$ROOT/harness/contrat_servi.py" "$d/servi.json" "$d/contrat-servi.json" http://cible:8080 >> "$d/contrat-servi.txt" 2>&1 || return 1
}
