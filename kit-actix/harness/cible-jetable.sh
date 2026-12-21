#!/usr/bin/env bash
# Cible JETABLE et ISOLÉE des contrôles dynamiques (fuzz, DAST). Sourcé, jamais exécuté.
# Un réseau Docker INTERNE, sa propre base PostgreSQL (login sans privilège), le serveur actix du
# kit sous l'alias `cible:8080`, aucun port publié : ni la cible ni l'outil ne joignent
# l'extérieur, et la base partagée des gates n'est pas touchée. Même forme que kit-fastapi.
#   cible_construire                                          → compile le serveur (volume du kit)
#   cible_demarrer <nom> <cqrs|orm> <dossier des journaux>    → écrit $CIBLE_JETON, 0 si prête
#   cible_nettoyer                                            → retire conteneurs et réseau
# Le serveur journalise chaque réponse (`réponse "GET /api/todos HTTP/1.1" 200`, src/http/mod.rs) :
# les verdicts en lisent les statuts dans <dossier>/cible.txt (harness/dast_verdict.py), avec les paniques.
CIBLE_PG="postgres:16@sha256:3950ad7c3148ca2175ef1b6c36c9efbf78957ae8fbe8b3a5d7c35af50500382f"
# Image d'appoint, déjà épinglée par le kit, pour ouvrir le compte de la sonde (Python).
CIBLE_OUTIL="schemathesis/schemathesis:v4.34.4@sha256:1d25affc81d9ba08d6a6720ec645d6b95722b510d6ca69ff4395ef146d3270fe"
CIBLE_ID=""
cible_alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }
cible_nettoyer() {
  [ -n "$CIBLE_ID" ] || return 0
  docker rm -f "$CIBLE_ID-cible" "$CIBLE_ID-db" >/dev/null 2>&1; docker network rm "$CIBLE_ID" >/dev/null 2>&1; return 0
}
cible_construire() {
  ensure_rust_image || return 1
  nice -n 19 docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" todo-kit-rust:local \
    cargo build --quiet --bin server
}
cible_demarrer() {
  local persistance="$2" d="$3" i
  local db=(-e DB_HOST=db -e DB_PORT=5432 -e DB_NAME=jetable_app -e DB_USER=jetable_app -e DB_PASSWORD=jetable_app)
  cible_nettoyer; CIBLE_ID="$1"; CIBLE_JETON=""
  docker network create --internal "$CIBLE_ID" >/dev/null || return 1
  docker run -d --name "$CIBLE_ID-db" --network "$CIBLE_ID" --network-alias db --tmpfs /var/lib/postgresql/data \
    -e POSTGRES_USER=admin -e POSTGRES_PASSWORD="$(cible_alea 12)" -e POSTGRES_DB=admin "$CIBLE_PG" >/dev/null || return 1
  for i in $(seq 1 60); do docker exec "$CIBLE_ID-db" pg_isready -h 127.0.0.1 -U admin -d admin >/dev/null 2>&1 && break; sleep 1; done
  docker exec -i "$CIBLE_ID-db" psql -U admin -d admin -q -v ON_ERROR_STOP=1 >/dev/null <<'SQL' || return 1
CREATE ROLE jetable_app LOGIN PASSWORD 'jetable_app' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE DATABASE jetable_app OWNER jetable_app;
SQL
  # Le binaire vient du volume de compilation du kit, monté en lecture seule. TODO_ENV=development :
  # la cible parle en http, cookies sans `Secure` (jamais hors du harnais).
  # Second facteur exigé (ADR-009) : clé d'instance tirée pour cette cible, par l'environnement.
  TODO_MFA_KEY="$(cible_alea 32)"; export TODO_MFA_KEY
  docker run -d --name "$CIBLE_ID-cible" --network "$CIBLE_ID" --network-alias cible \
    -v "$ROOT":/app:ro -v todo_actix_target:/app/target:ro -w /app "${db[@]}" \
    -e HTTP_HOST=0.0.0.0 -e HTTP_PORT=8080 -e TODO_MIGRER=1 -e TODO_ENV=development -e TODO_REGISTRATION=open -e TODO_MFA_KEY \
    -e TODO_PERSISTENCE="$persistance" -e TODO_HTTP="${TODO_HTTP:-actix}" todo-kit-rust:local ./target/debug/server >/dev/null || return 1
  # Un compte, une session complète (mot de passe, enrôlement du second facteur, ADR-009), puis un
  # jeton porteur délivré depuis cette session récente, par les routes publiques, depuis un
  # conteneur du même réseau interne (harness/connexion.py, monté en lecture seule).
  CIBLE_JETON="$(docker run --rm -i --network "$CIBLE_ID" -e MDP="$(cible_alea 16)" \
    -v "$ROOT/harness/connexion.py":/outil/connexion.py:ro --entrypoint python "$CIBLE_OUTIL" - <<'PY'
import json, os, subprocess, sys, tempfile, time, urllib.request
B = "http://cible:8080"
for _ in range(120):
    try:
        urllib.request.urlopen(B + "/api/health", timeout=2); break
    except Exception:
        time.sleep(0.5)
ident = {"email": "sonde@exemple.test", "password": os.environ["MDP"]}
r = urllib.request.Request(B + "/api/auth/register", json.dumps(ident).encode(), {"Content-Type": "application/json"}, method="POST")
urllib.request.urlopen(r, timeout=10).read()
with tempfile.TemporaryDirectory() as d:
    chemin = os.path.join(d, "id.json")
    with open(chemin, "w") as f:
        json.dump(ident, f)
    sys.exit(subprocess.run([sys.executable, "-I", "-B", "/outil/connexion.py", "jeton", B, chemin]).returncode)
PY
)"
  [ -n "$CIBLE_JETON" ] || { docker logs "$CIBLE_ID-cible" > "$d/cible.txt" 2>&1; return 1; }
}
