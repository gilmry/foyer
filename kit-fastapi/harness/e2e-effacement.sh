#!/usr/bin/env bash
# Gate `effacement` (ADR-005) : les nouveaux standards (TODO_PROTECTION=par-personne) de bout en
# bout, contre uvicorn réel, PostgreSQL (base métier ET coffre de clés, deux bases) et OpenBao en
# **mode serveur**, l'application connectée par AppRole, la clé maîtresse et la clé d'index nées
# dans le dépôt (SOPS, clés age temporaires ; mêmes outils que kit-actix et kit-php).
#
#   1. la base métier ne contient que du chiffré (titres, courriels retrouvés par leur index
#      aveugle ; secrets TOTP sous la clé d'instance TODO_MFA_KEY, ADR-005 §10), le coffre que des
#      clés enveloppées (v1) ;
#   2. rotation de la clé maîtresse : tourner dans le dépôt, importer, `accounts rewrap`, relever
#      `min_decryption_version` ; tout se relit, une enveloppe v1 volée ne s'ouvre plus, même avec
#      l'accès de l'application ;
#   3. droit à l'effacement (`DELETE /api/auth/me`) : clés détruites et journalisées sans donnée
#      personnelle, compte et todos supprimés, l'autre personne intacte ;
#   4. la sauvegarde de la base métier prise AVANT l'effacement, restaurée : les chiffrés de A
#      reviennent, aucun ne se relit, et A ne peut même plus se connecter (son courriel restauré ne
#      s'ouvre plus) ;
#   5. la sauvegarde des clés prise avant, restaurée : la clé revient et rouvrirait les données ;
#      `accounts replay-journal` la détruit de nouveau, A reste effacée ;
#   6. perte totale (OpenBao, base métier, coffre de clés) : depuis les deux sauvegardes, le dépôt
#      et **une seule** clé age de secours jamais servie, tout se reconstruit (ADR-005 §13) ; B se
#      reconnecte par son courriel (même clé d'index), A reste effacée.
# Identifiants et cookies par fichier, jamais en argument. « 200 n » = code HTTP et nombre de
# todos rendus (« 200 0 » : réponse saine, rien à lire, pas une erreur muette).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image; ensure_postgres; ensure_secrets_image
PORT="${KIT_EFFACEMENT_PORT:-18084}"
PORT_BAO=$((OPENBAO_PORT + 11))
BASE="http://127.0.0.1:$PORT"; BAO="http://127.0.0.1:$PORT_BAO"
NOM_BAO=todo-openbao-fastapi-effacement; VOLUME=todo-openbao-fastapi-effacement-gate
export OPENBAO_ADDR="$BAO" OPENBAO_CLE=kit-fastapi
PROJET="$(mktemp -d)"; T="$(mktemp -d)"; chmod 700 "$T"; chmod 755 "$PROJET"
mkdir -p "$PROJET/secrets" "$PROJET/bao"; export KIT_PROJET="$PROJET"
cid=""
arreter_app() { if [ -n "$cid" ]; then docker logs "$cid" >> "$T/app.log" 2>&1 || true; docker stop "$cid" >/dev/null 2>&1 || true; fi; cid=""; }
nettoyer() {
  arreter_app
  docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true
  docker volume rm "$VOLUME" >/dev/null 2>&1 || true
  rm -rf "$PROJET" "$T"
}
trap nettoyer EXIT
docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true; docker volume rm "$VOLUME" >/dev/null 2>&1 || true

migrer() {
  kit_py python -m app.migrate up >/dev/null
  docker run --rm --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app "${CLES_ENV[@]}" \
    todo-kit-fastapi:local python -m app.migrate --cles up >/dev/null
}
reset_schema; reset_cles; migrer

cat > "$PROJET/bao/config.hcl" <<'HCL'
storage "file" { path = "/openbao/file" }
listener "tcp" {
  address     = "0.0.0.0:8200"
  tls_disable = true   # gate local sur 127.0.0.1 ; en production, TLS
}
disable_mlock = true
api_addr      = "http://127.0.0.1:8200"
HCL
chmod 644 "$PROJET/bao/config.hcl"
demarrer_bao() {
  docker run -d --name "$NOM_BAO" -p "127.0.0.1:$PORT_BAO:8200" \
    -v "$VOLUME":/openbao/file -v "$PROJET/bao/config.hcl":/openbao/config/kit.hcl:ro \
    "$OPENBAO_IMAGE" server -config=/openbao/config/kit.hcl >/dev/null
  for _ in $(seq 1 60); do curl -s -o /dev/null "$BAO/v1/sys/seal-status" && break; sleep 0.5; done
}
demarrer_bao

# Clés age jetables (ADR-005 §12) ; amorçage du coffre en mode serveur.
eval "$("$ROOT/harness/secrets/cles-temporaires.sh" 2>/dev/null)"; unset SOPS_AGE_KEY_FILE
ID_A="$PROJET/.secrets/age-temporaire/a1.txt"; ID_B="$PROJET/.secrets/age-temporaire/b2.txt"
"$ROOT/harness/secrets/cle-maitresse.sh" creer >/dev/null
SOPS_AGE_KEY_FILE="$ID_A" "$ROOT/harness/secrets/coffre-serveur.sh" amorcer > "$T/amorcage.log" 2>&1 \
  || { cat "$T/amorcage.log"; echo "  ✗ amorçage"; exit 1; }
operer() { SOPS_AGE_KEY_FILE="$ID_B" "$ROOT/harness/secrets/coffre-serveur.sh" "$@"; }

PROTECTION=(-e TODO_PROTECTION=par-personne -e CHIFFREMENT=openbao -e OPENBAO_ADDR="$BAO"
  -e OPENBAO_CLE="$OPENBAO_CLE" --env-file "$PROJET/.secrets/openbao-app.env")
demarrer_app() {
  arreter_app
  cid=$(docker run -d --rm --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app "${DB_ENV[@]}" \
    "${CLES_ENV[@]}" "${PROTECTION[@]}" -e TODO_SECRET_KEY="$CLE_INSTANCE" -e TODO_MFA_KEY="$CLE_MFA" -e TODO_REGISTRATION=open \
    -e TODO_PUBLIC_URL="$BASE" todo-kit-fastapi:local uvicorn app.http.app:app --host 127.0.0.1 --port "$PORT" --log-level warning)
  for _ in $(seq 1 60); do curl -sf "$BASE/api/health" >/dev/null 2>&1 && return 0; sleep 0.5; done
  echo "  ✗ serveur injoignable"; docker logs "$cid" 2>&1 | tail -5; return 1
}
CLE_INSTANCE="$(kit_alea 32)"   # la même d'un démarrage à l'autre : les sessions restent valides
CLE_MFA="$(kit_alea 32)"        # secret d'authentification de l'instance, gardé comme elle
demarrer_app
cli() {
  docker run --rm --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app "${DB_ENV[@]}" "${CLES_ENV[@]}" \
    "${PROTECTION[@]}" todo-kit-fastapi:local python -m app.accounts "$@"
}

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
code_moi() { curl -s -o /dev/null -w '%{http_code}' -H "@$T/$1.session" "$BASE/api/auth/me"; }
connexion() { python3 -I "$ROOT/harness/connexion.py" session "$BASE" "$T/$1.json" > "$T/$1.reprise" 2>/dev/null; echo $?; }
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
assert "aucun courriel en clair : chiffré sous la clé de sa personne, index aveugle" "2 0" \
  "$(kit_sql "SELECT count(*) FROM accounts WHERE email LIKE 'pp1:%' AND email_index LIKE 'vault:v1:%'") $(kit_sql "SELECT count(*) FROM accounts WHERE email LIKE '%@%' OR email_index LIKE '%@%'")"
assert "secrets TOTP chiffrés sous la clé d'instance, pas sous celle de la personne" 2 \
  "$(kit_sql "SELECT count(*) FROM second_factors WHERE active AND key_id NOT LIKE 'pp:%'")"
assert "la clé d'index vient du dépôt (hmac, sans rotation)" 1 "$(grep -c 'kit-fastapi-index importée (hmac)' "$T/amorcage.log" || true)"
assert "le courriel se relit en clair par l'API seulement" "$(sed -n 's/.*"email":"\([^"]*\)".*/\1/p' "$T/a.json")" \
  "$(champ email "$(curl -s -H "@$T/a.session" "$BASE/api/auth/me")")"
assert "une clé par personne, enveloppée v1" 2 "$(cles_sql "SELECT count(*) FROM cles_personnes WHERE convert_from(cle_enveloppee,'UTF8') LIKE 'vault:v1:%'")"
V1=$(cles_sql "SELECT convert_from(cle_enveloppee,'UTF8') FROM cles_personnes WHERE personne_id = '$B'")

echo "[2. rotation de la clé maîtresse et réenveloppement]"
SOPS_AGE_KEY_FILE="$ID_B" "$ROOT/harness/secrets/cle-maitresse.sh" tourner >/dev/null
operer importer > "$T/import.log" 2>&1 || { cat "$T/import.log"; assert "importer" 0 1; }
assert "la version 2 du dépôt est importée (second détenteur)" 1 "$(grep -c 'kit-fastapi v2 importée' "$T/import.log" || true)"
assert "accounts rewrap : deux clés réenveloppées sous v2" "2 clé(s), 2 réenveloppée(s), versions en usage : 2..2" "$(cli rewrap)"
assert "rejoué : rien à réenvelopper" "2 clé(s), 0 réenveloppée(s), versions en usage : 2..2" "$(cli rewrap)"
if operer relever-version 3 >/dev/null 2>&1; then assert "relever au-delà de la dernière version : refus" refus accepte
else assert "relever au-delà de la dernière version : refus" refus refus; fi
operer relever-version 2 > "$T/relever.log" 2>&1 || { cat "$T/relever.log"; assert "relever-version 2" 0 1; }
if operer relever-version 1 >/dev/null 2>&1; then assert "redescendre : refus" refus accepte
else assert "redescendre sous le minimum : refus" refus refus; fi
assert "tout se relit après rotation" "200 2" "$(lus a)"
assert "B se relit après rotation" "200 1" "$(lus b)"
set -a; source "$PROJET/.secrets/openbao-app.env"; set +a
printf 'X-Vault-Token: %s' "$(curl -s -X POST "$BAO/v1/auth/approle/login" --data-binary @- <<<"{\"role_id\":\"$OPENBAO_ROLE_ID\",\"secret_id\":\"$OPENBAO_SECRET_ID\"}" | jq -r .auth.client_token)" > "$T/bao.hdr"
unset OPENBAO_ROLE_ID OPENBAO_SECRET_ID
assert "une enveloppe v1 volée ne s'ouvre plus, même avec l'accès de l'application" 400 \
  "$(curl -s -o /dev/null -w '%{http_code}' -H "@$T/bao.hdr" -X POST "$BAO/v1/transit/decrypt/kit-fastapi" -d "{\"ciphertext\":\"$V1\"}")"
rm -f "$T/bao.hdr"; unset V1

# Sauvegardes prises AVANT l'effacement : la base métier entière, la table des clés du coffre.
# La base métier est sauvegardée par le rôle de sauvegarde (ici le superutilisateur de l'image) :
# sous la politique de ligne forcée (ADR-004), le login applicatif n'en lirait aucun todo.
docker exec todo-postgres pg_dump -U todo -d "$KIT_DB" > "$T/metier.sql"
cp "$T/a.session" "$T/a-avant.session"   # la session de A, volée avec la base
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
assert "second facteur et codes de A supprimés avec son compte (ON DELETE CASCADE)" "0 0" \
  "$(kit_sql "SELECT (SELECT count(*) FROM second_factors WHERE account_id = '$A') || ' ' || (SELECT count(*) FROM recovery_codes WHERE account_id = '$A')")"
assert "A ne se connecte plus" 1 "$(python3 -I "$ROOT/harness/connexion.py" session "$BASE" "$T/a.json" >/dev/null 2>&1; echo $?)"
assert "B intacte" "200 1" "$(lus b)"

echo "[4. la sauvegarde de la base métier, restaurée, ne rend rien]"
reset_schema
docker exec -i todo-postgres psql -U todo -d "$KIT_DB" -q -v ON_ERROR_STOP=1 < "$T/metier.sql" >/dev/null
assert "les chiffrés de A sont revenus" 2 "$(metier "$A" "SELECT count(*) FROM todos WHERE title LIKE 'pp1:%'")"
assert "ils ne se relisent pas (clé détruite)" "200 0" "$(lus a)"
assert "A ne peut plus se connecter : son courriel restauré ne s'ouvre plus" 1 "$(connexion a)"
assert "sa session restaurée ne nomme plus personne" 401 "$(code_moi a-avant)"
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

echo "[6. perte totale : tout se reconstruit depuis les sauvegardes et une seule clé age]"
docker exec todo-postgres pg_dump -U todo -d "$KIT_DB" > "$T/metier-final.sql"   # rôle de sauvegarde
docker exec todo-postgres pg_dump -U todo -d "$KIT_DB_CLES" > "$T/cles-final.sql"
arreter_app
docker rm -f "$NOM_BAO" >/dev/null; docker volume rm "$VOLUME" >/dev/null   # le cluster est perdu
reset_schema; reset_cles
assert "plus rien : ni OpenBao, ni comptes, ni clés" "0 0" \
  "$(docker ps -aq --filter name=$NOM_BAO | wc -l | tr -d ' ') $(cles_sql "SELECT count(*) FROM pg_tables WHERE tablename = 'cles_personnes'")"
# Un OpenBao neuf, amorcé avec l'identité de SECOURS du second détenteur (b1), jamais servie
# jusqu'ici. L'import rend v1 et v2 : on relève de nouveau le minimum à v2 (dernier rewrap).
demarrer_bao
ID_SECOURS="$PROJET/.secrets/age-temporaire/b1.txt"
SOPS_AGE_KEY_FILE="$ID_SECOURS" "$ROOT/harness/secrets/coffre-serveur.sh" reconstruire > "$T/reprise.log" 2>&1 \
  || { cat "$T/reprise.log"; assert "amorçage d'un OpenBao neuf depuis le dépôt" 0 1; }
assert "l'ancienne clé de descellement est archivée, pas écrasée" 1 \
  "$(ls "$PROJET"/.secrets/age-temporaire/descellement.sops.yaml.perdu-* 2>/dev/null | wc -l | tr -d ' ')"
assert "clé maîtresse (v1, v2) et clé d'index réimportées depuis le dépôt" "1 1 1" \
  "$(grep -c 'kit-fastapi v1 importée' "$T/reprise.log" || true) $(grep -c 'kit-fastapi v2 importée' "$T/reprise.log" || true) $(grep -c 'kit-fastapi-index importée (hmac)' "$T/reprise.log" || true)"
SOPS_AGE_KEY_FILE="$ID_SECOURS" "$ROOT/harness/secrets/coffre-serveur.sh" relever-version 2 >> "$T/reprise.log" 2>&1 \
  || { cat "$T/reprise.log"; assert "relever-version 2 après la reprise" 0 1; }
docker exec -i todo-postgres psql -U todo -d "$KIT_DB" -q -v ON_ERROR_STOP=1 < "$T/metier-final.sql" >/dev/null
docker exec -i todo-postgres psql -U todo -d "$KIT_DB_CLES" -q -v ON_ERROR_STOP=1 < "$T/cles-final.sql" >/dev/null
demarrer_app
assert "B se connecte par son courriel : l'index restauré retrouve son compte" 0 "$(connexion b)"
cp "$T/b.reprise" "$T/b.session"
assert "et relit tout" "200 1" "$(lus b)"
assert "son courriel se relit" "$(sed -n 's/.*"email":"\([^"]*\)".*/\1/p' "$T/b.json")" "$(champ email "$(curl -s -H "@$T/b.session" "$BASE/api/auth/me")")"
assert "A, effacée, reste effacée" "1 200 0" "$(connexion a) $(lus a-avant)"
ecrire b "$TB-apres"
assert "B écrit de nouveau" "200 2" "$(lus b)"

arreter_app
journaux=$(cat "$T/app.log" "$T"/*.log 2>/dev/null; docker logs "$NOM_BAO" 2>&1)
assert "aucun titre ni jeton dans les journaux" 0 "$(grep -cE 'secret-de-(a|b)|hvs\.|s\.[A-Za-z0-9]{20,}' <<<"$journaux" || true)"
assert "aucun courriel dans les journaux" 0 "$(grep -c '@exemple.invalid' <<<"$journaux" || true)"

echo ""
if [ "$echecs" -eq 0 ]; then echo "effacement: 🟢 effacement cryptographique prouvé"; else echo "effacement: 🔴 $echecs échec(s)"; exit 1; fi
