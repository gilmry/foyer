#!/usr/bin/env bash
# Gate `effacement` (ADR-005) : les nouveaux standards (TODO_PROTECTION=par-personne) de bout en
# bout, contre uvicorn réel, PostgreSQL (base métier ET coffre de clés, deux bases) et OpenBao en
# mode dev (jeton fixe ; le mode serveur et l'accès AppRole sont hors de ce gate, voir l'ADR).
#
#   1. la base métier ne contient que du chiffré, le coffre que des clés enveloppées (v1) ;
#   2. rotation de la clé maîtresse : `accounts rewrap`, puis `min_decryption_version` relevé ;
#      tout se relit, une enveloppe v1 gardée de côté ne s'ouvre plus ;
#   3. droit à l'effacement (`DELETE /api/auth/me`) : clés détruites et journalisées sans donnée
#      personnelle, compte et todos supprimés, l'autre personne intacte ;
#   4. la sauvegarde de la base métier prise AVANT l'effacement, restaurée : les chiffrés de A
#      reviennent, aucun ne se relit (sa clé n'existe plus) ;
#   5. la sauvegarde des clés prise avant, restaurée : la clé revient et rouvrirait les données ;
#      `accounts replay-journal` la détruit de nouveau, A reste effacée.
# Identifiants et cookies par fichier, jamais en argument. « 200 n » = code HTTP et nombre de
# todos rendus (« 200 0 » : réponse saine, rien à lire, pas une erreur muette).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image; ensure_postgres; ensure_openbao
PORT="${KIT_EFFACEMENT_PORT:-18084}"
BASE="http://127.0.0.1:$PORT"
BAO="http://127.0.0.1:$OPENBAO_PORT"
T="$(mktemp -d)"; chmod 700 "$T"
cid=""
trap '[ -n "$cid" ] && docker stop "$cid" >/dev/null 2>&1; arreter_openbao; rm -rf "$T"' EXIT

reset_schema; reset_cles
kit_py python -m app.migrate up >/dev/null
docker run --rm --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app "${CLES_ENV[@]}" \
  todo-kit-fastapi:local python -m app.migrate --cles up >/dev/null

PROTECTION=(-e TODO_PROTECTION=par-personne -e CHIFFREMENT=openbao)
cid=$(docker run -d --rm --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app "${DB_ENV[@]}" \
  "${CLES_ENV[@]}" "${OPENBAO_ENV[@]}" "${PROTECTION[@]}" \
  -e TODO_SECRET_KEY="$(kit_alea 32)" -e TODO_MFA_KEY="$(kit_alea 32)" -e TODO_REGISTRATION=open \
  -e TODO_PUBLIC_URL="$BASE" todo-kit-fastapi:local uvicorn app.http.app:app --host 127.0.0.1 --port "$PORT" --log-level warning)
for _ in $(seq 1 60); do curl -sf "$BASE/api/health" >/dev/null 2>&1 && break; sleep 0.5; done
cli() {
  docker run --rm --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app "${DB_ENV[@]}" "${CLES_ENV[@]}" \
    "${OPENBAO_ENV[@]}" "${PROTECTION[@]}" todo-kit-fastapi:local python -m app.accounts "$@"
}
bao() { curl -s -H "X-Vault-Token: $OPENBAO_JETON_DEV" "$@"; }

echecs=0
assert() { if [ "$2" = "$3" ]; then echo "  ✓ $1"; else echo "  ✗ $1 : attendu « $2 », obtenu « $3 »"; echecs=$((echecs + 1)); fi; }
champ() { printf '%s' "$2" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }
alea() { head -c "${1:-8}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }
compte() {
  printf '{"email":"%s-%s@exemple.invalid","password":"%s"}' "$1" "$(alea 4)" "$(alea 18)" > "$T/$1.json"
  curl -s -o /dev/null -X POST "$BASE/api/auth/register" -H 'Content-Type: application/json' --data-binary "@$T/$1.json"
  python3 -I "$ROOT/harness/connexion.py" session "$BASE" "$T/$1.json" > "$T/$1.session"
}
ecrire() { curl -s -o /dev/null -H "@$T/$1.session" -H "Origin: $BASE" -H 'Content-Type: application/json' \
  -X POST "$BASE/api/todos" -d "{\"title\":\"$2\"}"; }
lus() {  # « code nombre » des todos rendus à $1
  local r; r=$(curl -s -w '\n%{http_code}' -H "@$T/$1.session" "$BASE/api/todos")
  printf '%s %s' "$(printf '%s' "$r" | tail -n1)" "$(printf '%s' "$r" | sed '$d' | grep -o '"id"' | wc -l | tr -d ' ')"
}
moi() { champ id "$(curl -s -H "@$T/$1.session" "$BASE/api/auth/me")"; }
metier() {  # $1 propriétaire, $2 requête : lue par le login applicatif sous la politique de ligne
  docker exec todo-postgres psql -U "$KIT_DB" -d "$KIT_DB" -tA \
    -c "SELECT set_config('todo.owner_id', '$1', false) IS NULL" -c "$2" | tail -n1
}

echo "[1. nouveaux standards : la base ne contient que du chiffré]"
compte a; compte b
TA="secret-de-a-$(alea 4)"; TB="secret-de-b-$(alea 4)"
ecrire a "$TA"; ecrire a "$TA-bis"; ecrire b "$TB"
A=$(moi a); B=$(moi b)
assert "A relit ses deux todos" "200 2" "$(lus a)"
assert "aucun titre clair dans la base métier" 0 "$(metier "$A" "SELECT count(*) FROM todos WHERE title NOT LIKE 'pp1:%' OR title LIKE '%secret%'")"
assert "une clé par personne, enveloppée v1" 2 "$(cles_sql "SELECT count(*) FROM cles_personnes WHERE convert_from(cle_enveloppee,'UTF8') LIKE 'vault:v1:%'")"
V1=$(cles_sql "SELECT convert_from(cle_enveloppee,'UTF8') FROM cles_personnes WHERE personne_id = '$B'")

echo "[2. rotation de la clé maîtresse et réenveloppement]"
bao -o /dev/null -X POST "$BAO/v1/transit/keys/kit-fastapi/rotate"
assert "accounts rewrap : deux clés réenveloppées sous v2" "2 clé(s), 2 réenveloppée(s), versions en usage : 2..2" "$(cli rewrap)"
assert "rejoué : rien à réenvelopper" "2 clé(s), 0 réenveloppée(s), versions en usage : 2..2" "$(cli rewrap)"
bao -o /dev/null -X POST "$BAO/v1/transit/keys/kit-fastapi/config" -d '{"min_decryption_version":2}'
assert "tout se relit après rotation" "200 2" "$(lus a)"
assert "B se relit après rotation" "200 1" "$(lus b)"
assert "une enveloppe v1 gardée de côté ne s'ouvre plus" 400 \
  "$(bao -o /dev/null -w '%{http_code}' -X POST "$BAO/v1/transit/decrypt/kit-fastapi" -d "{\"ciphertext\":\"$V1\"}")"

# Sauvegardes prises AVANT l'effacement : la base métier entière, la table des clés du coffre.
docker exec todo-postgres pg_dump -U todo -d "$KIT_DB" > "$T/metier.sql"
docker exec todo-postgres pg_dump -U todo -d "$KIT_DB_CLES" --data-only -t cles_personnes > "$T/cles.sql"

echo "[3. droit à l'effacement]"
assert "sans la phrase → 400" 400 "$(curl -s -o /dev/null -w '%{http_code}' -H "@$T/a.session" -H "Origin: $BASE" \
  -H 'Content-Type: application/json' -X DELETE "$BASE/api/auth/me" -d '{"confirmation":"oui"}')"
assert "DELETE /api/auth/me → 200" '{"erased":true}' "$(curl -s -H "@$T/a.session" -H "Origin: $BASE" \
  -H 'Content-Type: application/json' -X DELETE "$BASE/api/auth/me" -d '{"confirmation":"effacer mon compte"}')"
assert "clés de A détruites" 0 "$(cles_sql "SELECT count(*) FROM cles_personnes WHERE personne_id = '$A'")"
assert "destruction journalisée, motif effacement" "1 effacement" "$(cles_sql "SELECT count(*) || ' ' || max(motif) FROM destructions")"
assert "le journal ne contient ni la personne ni son courriel" 0 \
  "$(cles_sql "SELECT count(*) FROM destructions d WHERE row_to_json(d)::text LIKE '%$A%' OR row_to_json(d)::text LIKE '%@%'")"
assert "compte de A supprimé" 0 "$(metier "$A" "SELECT count(*) FROM accounts WHERE id = '$A'")"
assert "todos de A supprimés" 0 "$(metier "$A" "SELECT count(*) FROM todos")"
assert "A ne se connecte plus" 1 "$(python3 -I "$ROOT/harness/connexion.py" session "$BASE" "$T/a.json" >/dev/null 2>&1; echo $?)"
assert "B intacte" "200 1" "$(lus b)"

echo "[4. la sauvegarde de la base métier, restaurée, ne rend rien]"
reset_schema
docker exec -i todo-postgres psql -U todo -d "$KIT_DB" -q -v ON_ERROR_STOP=1 < "$T/metier.sql" >/dev/null
assert "les chiffrés de A sont revenus" 2 "$(metier "$A" "SELECT count(*) FROM todos WHERE title LIKE 'pp1:%'")"
assert "ils ne se relisent pas (clé détruite)" "200 0" "$(lus a)"
assert "B intacte" "200 1" "$(lus b)"

echo "[5. la sauvegarde du coffre, restaurée, est corrigée par le journal]"
cles_sql "DELETE FROM cles_personnes" >/dev/null
docker exec -i todo-postgres psql -U todo -d "$KIT_DB_CLES" -q -v ON_ERROR_STOP=1 < "$T/cles.sql" >/dev/null
assert "la clé de A est revenue" 1 "$(cles_sql "SELECT count(*) FROM cles_personnes WHERE personne_id = '$A'")"
assert "témoin : elle rouvrirait les données de A" "200 2" "$(lus a)"
assert "accounts replay-journal" "1 destruction(s) du journal rejouée(s)" "$(cli replay-journal)"
assert "la clé de A est de nouveau détruite" 0 "$(cles_sql "SELECT count(*) FROM cles_personnes WHERE personne_id = '$A'")"
assert "A reste effacée" "200 0" "$(lus a)"
assert "B intacte" "200 1" "$(lus b)"

echo ""
if [ "$echecs" -eq 0 ]; then echo "effacement: 🟢 effacement cryptographique prouvé"; else echo "effacement: 🔴 $echecs échec(s)"; exit 1; fi
