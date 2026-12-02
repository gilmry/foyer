#!/usr/bin/env bash
# Fuzz du contrat (lettre de mission sécurité, story 4) : rapport d'EXIGENCE DE JALON, jamais
# bloquant. Cible : « aucune erreur 500 déclenchable par l'appelant », sur les DEUX adaptateurs
# HTTP (FastAPI, Starlette), à partir du contrat versionné openapi/todos.openapi.json.
# Schemathesis (image épinglée par empreinte), déterministe (graine fixe). Tout est JETABLE et
# ISOLÉ : un réseau Docker interne par passage, sa propre base PostgreSQL (login sans privilège),
# aucun port publié ; ni la cible ni l'outil ne joignent l'extérieur, et la base partagée des
# gates n'est pas touchée. `POST /api/auth/logout` est exclu : il révoquerait le jeton du fuzz.
# Rapport : harness/rapports/fuzz/<adaptateur>/ (JUnit, sortie.txt) et fuzz.sarif.
# Durée : une à trois minutes. HORS ci.sh. FUZZ_EXEMPLES (60), FUZZ_HTTP ("fastapi starlette").
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/fuzz"
ST="schemathesis/schemathesis:v4.34.4@sha256:1d25affc81d9ba08d6a6720ec645d6b95722b510d6ca69ff4395ef146d3270fe"
PG="postgres:16@sha256:3950ad7c3148ca2175ef1b6c36c9efbf78957ae8fbe8b3a5d7c35af50500382f"
source "$ROOT/harness/ensure-images.sh"
ensure_py_image 2>/dev/null || { echo "fuzz (jalon) : ⚠ rapport non produit (image du kit indisponible) ; rien n'est bloqué"; exit 0; }
ID="kit-fuzz-$$"
nettoyer() { docker rm -f "$ID-cible" "$ID-db" >/dev/null 2>&1; docker network rm "$ID" >/dev/null 2>&1; return 0; }
trap nettoyer EXIT
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
DB=(-e DB_HOST=db -e DB_PORT=5432 -e DB_NAME=fuzz_app -e DB_USER=fuzz_app -e DB_PASSWORD=fuzz_app)
DEBUT=$(date +%s)

un_passage() {  # $1 : adaptateur HTTP
  local http="$1" d="$SORTIE/$1" jeton i
  mkdir -p "$d"; nettoyer
  docker network create --internal "$ID" >/dev/null || return 1
  docker run -d --name "$ID-db" --network "$ID" --network-alias db --tmpfs /var/lib/postgresql/data \
    -e POSTGRES_USER=admin -e POSTGRES_PASSWORD="$(kit_alea 12)" -e POSTGRES_DB=admin "$PG" >/dev/null || return 1
  for i in $(seq 1 60); do docker exec "$ID-db" psql -U admin -d admin -c 'select 1' >/dev/null 2>&1 && break; sleep 1; done
  docker exec -i "$ID-db" psql -U admin -d admin -q -v ON_ERROR_STOP=1 >/dev/null <<'SQL' || return 1
CREATE ROLE fuzz_app LOGIN PASSWORD 'fuzz_app' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE DATABASE fuzz_app OWNER fuzz_app;
SQL
  docker run --rm --network "$ID" -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app -e PYTHONDONTWRITEBYTECODE=1 \
    "${DB[@]}" todo-kit-fastapi:local python -m app.migrate up >/dev/null 2>"$d/migration.txt" || return 1
  docker run -d --name "$ID-cible" --network "$ID" --network-alias cible -v "$ROOT":/app:ro -w /app \
    -e PYTHONPATH=/app -e PYTHONDONTWRITEBYTECODE=1 "${DB[@]}" -e TODO_SECRET_KEY="$(kit_alea 32)" \
    -e TODO_REGISTRATION=open -e TODO_PUBLIC_URL=http://cible:8080 -e TODO_HTTP="$http" \
    -e TODO_PERSISTENCE="${TODO_PERSISTENCE:-cqrs}" todo-kit-fastapi:local \
    uvicorn app.http.app:app --host 0.0.0.0 --port 8080 --log-level warning >/dev/null || return 1
  # Un compte et son jeton porteur, créés par les routes publiques, depuis la cible elle-même.
  jeton="$(docker exec -i -e MDP="$(kit_alea 16)" "$ID-cible" python - <<'PY'
import json, os, time, urllib.request
def poster(chemin, corps):
    r = urllib.request.Request("http://127.0.0.1:8080" + chemin, json.dumps(corps).encode(), {"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=10))
for _ in range(40):
    try:
        urllib.request.urlopen("http://127.0.0.1:8080/api/health", timeout=2); break
    except Exception:
        time.sleep(0.5)
ident = {"email": "fuzz@exemple.test", "password": os.environ["MDP"]}
poster("/api/auth/register", ident)
print(poster("/api/auth/token", ident)["token"])
PY
)"
  [ -n "$jeton" ] || { docker logs "$ID-cible" > "$d/cible.txt" 2>&1; return 1; }
  # Le jeton passe par un fichier d'en-têtes monté, pas par la ligne de commande.
  printf 'Authorization: Bearer %s\n' "$jeton" > "$d/.entete"; chmod 600 "$d/.entete"
  nice -n 19 docker run --rm --network "$ID" -u "$(id -u):$(id -g)" -v "$ROOT/openapi":/contrat:ro -v "$d":/rapport \
    --entrypoint sh "$ST" -c 'exec schemathesis run /contrat/todos.openapi.json --url http://cible:8080 \
      -H "$(cat /rapport/.entete)" --checks not_a_server_error --exclude-operation-id logout \
      --max-examples "$0" --seed 1 --generation-deterministic --continue-on-failure \
      --report junit --report-dir /rapport' "${FUZZ_EXEMPLES:-60}" > "$d/sortie.txt" 2>&1
  echo $? > "$d/code"; rm -f "$d/.entete"
  docker logs "$ID-cible" > "$d/cible.txt" 2>&1
  nettoyer
}

for http in ${FUZZ_HTTP:-fastapi starlette}; do
  un_passage "$http" || { echo "fuzz (jalon) : ⚠ $http : la cible n'a pas démarré ; rien n'est bloqué"; nettoyer; }
done

python3 -I - "$SORTIE" "$(( $(date +%s) - DEBUT ))" <<'PY'
import glob, json, os, re, sys
import xml.etree.ElementTree as ET
sortie, duree = sys.argv[1], sys.argv[2]
resultats, lignes = [], []
for d in sorted(glob.glob(os.path.join(sortie, "*", ""))):
    http = os.path.basename(os.path.dirname(d))
    cas = echecs = 0
    for x in glob.glob(os.path.join(d, "*.xml")):
        for tc in ET.parse(x).getroot().iter("testcase"):
            cas += 1
            for f in list(tc.findall("failure")) + list(tc.findall("error")):
                echecs += 1
                resultats.append({"ruleId": "erreur-serveur", "level": "error",
                    "message": {"text": "%s, %s : %s" % (http, tc.get("name"), (f.get("message") or f.text or "")[:400])},
                    "locations": [{"physicalLocation": {"artifactLocation": {"uri": "openapi/todos.openapi.json"}}}]})
    try:
        txt = open(os.path.join(d, "sortie.txt"), encoding="utf-8", errors="replace").read()
    except OSError:
        txt = ""
    m = re.search(r"Test cases:\s*\n\s*(.+)", txt)
    code = open(os.path.join(d, "code")).read().strip() if os.path.exists(os.path.join(d, "code")) else "?"
    lignes.append("%s : %d opération(s), %d en échec, code %s%s" % (http, cas, echecs, code, (" (" + m.group(1).strip() + ")") if m else ""))
json.dump({"version": "2.1.0", "$schema": "https://json.schemastore.org/sarif-2.1.0.json",
           "runs": [{"tool": {"driver": {"name": "schemathesis", "version": "4.34.4",
                     "rules": [{"id": "erreur-serveur", "shortDescription": {"text": "Erreur 500 déclenchable par l'appelant"}}]}},
                     "results": resultats}]}, open(os.path.join(sortie, "fuzz.sarif"), "w"), ensure_ascii=False, indent=1)
print("fuzz (jalon, non bloquant) : %s — harness/rapports/fuzz/, %s s" % (" ; ".join(lignes) or "aucun passage", duree))
PY
exit 0
