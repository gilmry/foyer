#!/usr/bin/env bash
# Gate `conformite` — le back SERT le contrat (foyer#90, skills/contrat-api.md, élément 4).
# tests/contrat.rs compare la forme du spec annoté au contrat ; ici on vérifie les réponses
# RÉELLES : Schemathesis (image épinglée par empreinte, déterministe) joue chaque opération du
# contrat versionné openapi/todos.openapi.json contre le serveur actix réel et sa base, et exige
# que chaque code soit documenté, que chaque corps suive son schéma, que les en-têtes et les types
# de contenu soient ceux du contrat, et qu'aucune réponse ne soit une erreur 5xx.
# Exclues : `logout` (révoquerait le jeton du passage), `issueToken` et `eraseAccount` (session
# seulement : refus 403, déjà au contrat et joués par e2e-smoke).
# Rouge sur toute opération en échec, sur un code de sortie non nul, ou sans rapport.
# Rapport : harness/rapports/conformite/ (JUnit, sortie.txt, journal du serveur). CONFORMITE_EXEMPLES (40).
# TODO_HTTP=axum : le même passage contre le second adaptateur HTTP (rapport conformite-axum/).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/conformite$([ "${TODO_HTTP:-actix}" = actix ] || echo "-$TODO_HTTP")"
ST="schemathesis/schemathesis:v4.34.4@sha256:1d25affc81d9ba08d6a6720ec645d6b95722b510d6ca69ff4395ef146d3270fe"
PORT="${CONFORMITE_PORT:-18081}"
BASE="http://127.0.0.1:$PORT"
source "$ROOT/harness/ensure-images.sh"
rm -rf "$SORTIE" && mkdir -p "$SORTIE" && chmod 700 "$SORTIE"
T="$(mktemp -d)"; chmod 700 "$T"
cid=""
nettoyer() { [ -n "$cid" ] && { docker logs "$cid" > "$SORTIE/serveur.txt" 2>&1; docker stop "$cid" >/dev/null 2>&1; }; rm -rf "$T" "$SORTIE/.entete"; return 0; }
trap nettoyer EXIT
rouge() { echo "conformite : 🔴 $1"; exit 1; }
alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }
DEBUT=$(date +%s)

ensure_rust_image && ensure_postgres || rouge "rapport non produit (images ou base indisponibles)"
docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" todo-kit-rust:local cargo build --quiet --bin server \
  || rouge "rapport non produit (le serveur ne compile pas)"
reset_schema
cid=$(docker run -d --rm --network host -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" "${DB_ENV[@]}" \
  -e HTTP_HOST=127.0.0.1 -e HTTP_PORT="$PORT" -e TODO_MIGRER=1 -e TODO_ENV=development -e TODO_REGISTRATION=open -e TODO_HTTP="${TODO_HTTP:-actix}" \
  todo-kit-rust:local ./target/debug/server) || rouge "rapport non produit (le serveur ne démarre pas)"
for _ in $(seq 1 60); do curl -s -f "$BASE/api/health" >/dev/null 2>&1 && break; sleep 0.5; done
curl -s -f "$BASE/api/health" >/dev/null || rouge "rapport non produit (le serveur ne répond pas)"

# Un compte, une session, puis un jeton porteur (seulement depuis une session) pour le passage.
printf '{"email":"conformite-%s@exemple.test","password":"%s"}' "$(alea 4)" "$(alea)" > "$T/id.json"
curl -s -o /dev/null -H 'Content-Type: application/json' --data-binary @"$T/id.json" "$BASE/api/auth/register"
curl -s -o /dev/null -c "$T/jar" -H 'Content-Type: application/json' --data-binary @"$T/id.json" "$BASE/api/auth/login"
csrf="$(awk '$6 == "todo_csrf" {print $7}' "$T/jar")"
printf 'X-CSRF-Token: %s\n' "$csrf" > "$T/csrf"
jeton="$(curl -s -b "$T/jar" -H @"$T/csrf" -X POST "$BASE/api/auth/token" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')"
[ -n "$jeton" ] || rouge "rapport non produit (aucun jeton porteur pour le passage)"
# Le jeton passe par un fichier d'en-têtes monté, jamais par la ligne de commande.
printf 'Authorization: Bearer %s\n' "$jeton" > "$SORTIE/.entete"; chmod 600 "$SORTIE/.entete"

nice -n 19 docker run --rm --network host -u "$(id -u):$(id -g)" -v "$ROOT/openapi":/contrat:ro -v "$SORTIE":/rapport \
  --entrypoint sh "$ST" -c 'exec schemathesis run /contrat/todos.openapi.json --url "$1" \
    -H "$(cat /rapport/.entete)" \
    --checks not_a_server_error,status_code_conformance,content_type_conformance,response_headers_conformance,response_schema_conformance \
    --exclude-operation-id logout --exclude-operation-id issueToken --exclude-operation-id eraseAccount \
    --max-examples "$0" --seed 1 --generation-deterministic --continue-on-failure \
    --report junit --report-dir /rapport' "${CONFORMITE_EXEMPLES:-40}" "$BASE" > "$SORTIE/sortie.txt" 2>&1
echo $? > "$SORTIE/code"

python3 -I - "$SORTIE" "$(( $(date +%s) - DEBUT ))" <<'PY'
import glob, os, re, sys
import xml.etree.ElementTree as ET
sortie, duree = sys.argv[1], sys.argv[2]
cas = echecs = 0
noms = []
for x in glob.glob(os.path.join(sortie, "*.xml")):
    for tc in ET.parse(x).getroot().iter("testcase"):
        cas += 1
        if tc.findall("failure") or tc.findall("error"):
            echecs += 1
            noms.append(tc.get("name", "?"))
code = open(os.path.join(sortie, "code")).read().strip()
txt = open(os.path.join(sortie, "sortie.txt"), encoding="utf-8", errors="replace").read()
m = re.search(r"Test cases:\s*\n\s*(.+)", txt)
rouge = cas == 0 or echecs > 0 or code != "0"
for n in noms:
    print("  ✗ %s" % n)
print("conformite : %s %d opération(s), %d en échec, code %s%s — harness/rapports/%s/, %s s" % (
    "🔴" if rouge else "🟢", cas, echecs, code, (" (" + m.group(1).strip() + ")") if m else "", os.path.basename(sortie.rstrip("/")), duree))
sys.exit(1 if rouge else 0)
PY
