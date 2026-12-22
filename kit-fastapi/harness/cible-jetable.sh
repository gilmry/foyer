#!/usr/bin/env bash
# Cible JETABLE et ISOLÉE des contrôles dynamiques (fuzz, DAST). Sourcé, jamais exécuté.
# Un réseau Docker INTERNE, sa propre base PostgreSQL (login sans privilège), le service du kit
# sous l'alias `cible:8080`, aucun port publié : ni la cible ni l'outil ne joignent l'extérieur,
# et la base partagée des gates n'est pas touchée.
#   cible_demarrer <nom> <fastapi|starlette> <dossier des journaux>  → écrit $CIBLE_JETON, 0 si prête ;
#                    écrit aussi <dossier>/contrat-servi.json : le contrat RÉDUIT aux opérations que le
#                    code sert (harness/contrat_servi.py ; les autres ne prouveraient qu'un 404)
#   cible_nettoyer                                                    → retire conteneurs et réseau
CIBLE_PG="postgres:16@sha256:3950ad7c3148ca2175ef1b6c36c9efbf78957ae8fbe8b3a5d7c35af50500382f"
CIBLE_ID=""
cible_nettoyer() {
  [ -n "$CIBLE_ID" ] || return 0
  docker rm -f "$CIBLE_ID-cible" "$CIBLE_ID-db" >/dev/null 2>&1; docker network rm "$CIBLE_ID" >/dev/null 2>&1; return 0
}
cible_demarrer() {
  local http="$2" d="$3" i
  local db=(-e DB_HOST=db -e DB_PORT=5432 -e DB_NAME=jetable_app -e DB_USER=jetable_app -e DB_PASSWORD=jetable_app)
  cible_nettoyer; CIBLE_ID="$1"; CIBLE_JETON=""
  docker run --rm --network none -v "$ROOT":/app:ro -v "$d":/sortie -u "$(id -u):$(id -g)" -w /app -e PYTHONPATH=/app \
    -e PYTHONDONTWRITEBYTECODE=1 -e TODO_ENV=development todo-kit-fastapi:local \
    python harness/contrat_servi.py /sortie/contrat-servi.json http://cible:8080 > "$d/contrat-servi.txt" 2>&1 || return 1
  docker network create --internal "$CIBLE_ID" >/dev/null || return 1
  docker run -d --name "$CIBLE_ID-db" --network "$CIBLE_ID" --network-alias db --tmpfs /var/lib/postgresql/data \
    -e POSTGRES_USER=admin -e POSTGRES_PASSWORD="$(kit_alea 12)" -e POSTGRES_DB=admin "$CIBLE_PG" >/dev/null || return 1
  for i in $(seq 1 60); do docker exec "$CIBLE_ID-db" psql -U admin -d admin -c 'select 1' >/dev/null 2>&1 && break; sleep 1; done
  docker exec -i "$CIBLE_ID-db" psql -U admin -d admin -q -v ON_ERROR_STOP=1 >/dev/null <<'SQL' || return 1
CREATE ROLE jetable_app LOGIN PASSWORD 'jetable_app' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE DATABASE jetable_app OWNER jetable_app;
SQL
  docker run --rm --network "$CIBLE_ID" -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app -e PYTHONDONTWRITEBYTECODE=1 \
    "${db[@]}" todo-kit-fastapi:local python -m app.migrate up >/dev/null 2>"$d/migration.txt" || return 1
  docker run -d --name "$CIBLE_ID-cible" --network "$CIBLE_ID" --network-alias cible -v "$ROOT":/app:ro -w /app \
    -e PYTHONPATH=/app -e PYTHONDONTWRITEBYTECODE=1 "${db[@]}" -e TODO_SECRET_KEY="$(kit_alea 32)" -e TODO_MFA_KEY="$(kit_alea 32)" \
    -e TODO_REGISTRATION=open -e TODO_PUBLIC_URL=http://cible:8080 -e TODO_HTTP="$http" \
    -e TODO_PERSISTENCE="${TODO_PERSISTENCE:-cqrs}" todo-kit-fastapi:local \
    uvicorn app.http.app:app --host 0.0.0.0 --port 8080 --log-level "${CIBLE_JOURNAL:-warning}" >/dev/null || return 1
  # Un compte et son jeton porteur, créés par les routes publiques, depuis la cible elle-même :
  # inscription, enrôlement du second facteur, session, puis jeton depuis la session (harness/connexion.py).
  CIBLE_JETON="$(docker exec -i -e MDP="$(kit_alea 16)" -e PYTHONPATH=/app -e CONNEXION_ORIGINE=http://cible:8080 "$CIBLE_ID-cible" python - <<'PY'
import os, time, urllib.request
from harness import connexion
base = "http://127.0.0.1:8080"
for _ in range(40):
    try:
        urllib.request.urlopen(base + "/api/health", timeout=2); break
    except Exception:
        time.sleep(0.5)
ident = {"email": "sonde@exemple.test", "password": os.environ["MDP"]}
connexion.poster(base, "/api/auth/register", ident)
print(connexion.jeton(base, ident))
PY
)"
  [ -n "$CIBLE_JETON" ] || { docker logs "$CIBLE_ID-cible" > "$d/cible.txt" 2>&1; return 1; }
}
