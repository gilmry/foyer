#!/usr/bin/env bash
# Gate `effacement` : les nouveaux standards (TODO_PROTECTION=par-personne) de bout en bout, contre
# un vrai PostgreSQL (base métier ET coffre de clés séparé) et un vrai OpenBao en mode serveur,
# l'application connectée par AppRole (ADR-002).
#
#   1. la base métier ne contient que du chiffré (titres et courriels, ces derniers retrouvés par
#      leur index aveugle, ADR-002 point 11), le coffre que des clés enveloppées (v1) ;
#   2. rotation de la clé maîtresse (ADR-002, point 6.2) : tourner, importer, `accounts rewrap`,
#      relever `min_decryption_version` ; tout se relit, une enveloppe v1 volée ne s'ouvre plus,
#      même avec l'accès de l'application ; relever au-delà ou redescendre : refus ;
#   3. droit à l'effacement (`DELETE /api/auth/me`) : clé détruite et journalisée sans donnée
#      personnelle, compte et todos supprimés, l'autre personne intacte ;
#   4. sauvegarde de la base métier prise AVANT l'effacement, restaurée : les chiffrés reviennent,
#      rien ne se relit (la clé n'existe plus), et A ne peut même plus se connecter ;
#   5. sauvegarde du coffre prise avant, restaurée : la clé revient, `accounts replay-journal` la
#      détruit de nouveau ;
#   6. perte totale (OpenBao, base métier, coffre de clés) : depuis les deux sauvegardes, le dépôt
#      et **une seule** clé age de secours, tout se reconstruit — clé maîtresse (toutes versions),
#      clé d'index (les connexions par courriel retrouvent leurs comptes), accès de l'application.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_rust_image; ensure_postgres; ensure_secrets_image
PORT_BAO=$((OPENBAO_PORT + 11)); PORT="${KIT_EFFACEMENT_PORT:-18082}"
BAO="http://127.0.0.1:$PORT_BAO"; BASE="http://127.0.0.1:$PORT"
NOM_BAO=todo-openbao-effacement; VOLUME=todo-openbao-effacement-gate; TTL=2
CLES_DB=kit_actix_cles
export OPENBAO_ADDR="$BAO" OPENBAO_CLE=kit-actix
CLES_URL="postgres://$CLES_DB:$CLES_DB@127.0.0.1:$KIT_PG_PORT/$CLES_DB"

echecs=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; echecs=$((echecs + 1)); }
verifier() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (attendu « $2 », obtenu « $3 »)"; fi; }
alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

PROJET="$(mktemp -d)"; T="$(mktemp -d)"; chmod 700 "$T"; cid=""
arreter_app() { [ -n "$cid" ] && docker stop "$cid" >/dev/null 2>&1 || true; cid=""; }
nettoyer() {
  arreter_app
  docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true
  docker volume rm "$VOLUME" >/dev/null 2>&1 || true
  docker exec -i todo-postgres psql -U todo -d todo -q -c "DROP DATABASE IF EXISTS $CLES_DB WITH (FORCE);" >/dev/null 2>&1 || true
  rm -rf "$PROJET" "$T"
}
trap nettoyer EXIT
docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true; docker volume rm "$VOLUME" >/dev/null 2>&1 || true
chmod 755 "$PROJET"; mkdir -p "$PROJET/secrets" "$PROJET/bao"
export KIT_PROJET="$PROJET"

# Deux bases, deux logins sans privilège : métier (celle des autres gates) et coffre de clés.
reset_schema
_psql_admin <<SQL
DO \$\$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$CLES_DB') THEN
    CREATE ROLE $CLES_DB LOGIN PASSWORD '$CLES_DB' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
  END IF;
END \$\$;
DROP DATABASE IF EXISTS $CLES_DB WITH (FORCE);
CREATE DATABASE $CLES_DB OWNER $CLES_DB;
SQL
sql_cles() { docker exec todo-postgres psql -U "$CLES_DB" -d "$CLES_DB" -tAc "$1"; }

cat > "$PROJET/bao/config.hcl" <<'EOF'
storage "file" { path = "/openbao/file" }
listener "tcp" {
  address     = "0.0.0.0:8200"
  tls_disable = true   # gate local sur 127.0.0.1 ; en production, TLS (Sluis, zone coffre)
}
disable_mlock = true
api_addr      = "http://127.0.0.1:8200"
EOF
chmod 644 "$PROJET/bao/config.hcl"
demarrer_bao() {
  docker run -d --name "$NOM_BAO" -p "127.0.0.1:$PORT_BAO:8200" \
    -v "$VOLUME":/openbao/file -v "$PROJET/bao/config.hcl":/openbao/config/kit.hcl:ro \
    "$OPENBAO_IMAGE" server -config=/openbao/config/kit.hcl >/dev/null
  for _ in $(seq 1 60); do curl -s -o /dev/null "$BAO/v1/sys/seal-status" && break; sleep 0.5; done
}
demarrer_bao

docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" todo-kit-rust:local cargo build --quiet --bin server --bin accounts

# Clés age jetables (ADR-002, point 10) ; amorçage du coffre en mode serveur.
eval "$("$ROOT/harness/secrets/cles-temporaires.sh" 2>/dev/null)"; unset SOPS_AGE_KEY_FILE
ID_A="$PROJET/.secrets/age-temporaire/a1.txt"; ID_B="$PROJET/.secrets/age-temporaire/b2.txt"
"$ROOT/harness/secrets/cle-maitresse.sh" creer >/dev/null
SOPS_AGE_KEY_FILE="$ID_A" "$ROOT/harness/secrets/coffre-serveur.sh" amorcer > "$T/amorcage.log" 2>&1 \
  || { cat "$T/amorcage.log"; echo "  ✗ amorçage"; exit 1; }
operer() { SOPS_AGE_KEY_FILE="$ID_B" "$ROOT/harness/secrets/coffre-serveur.sh" "$@"; }

# Second facteur exigé (ADR-009) : une clé d'instance pour tout le passage (redémarrages et
# restaurations gardent les facteurs enrôlés), par l'environnement.
TODO_MFA_KEY="$(alea 32)"; export TODO_MFA_KEY
PROTECTION=(-e TODO_PROTECTION=par-personne -e CHIFFREMENT=openbao-cache -e CHIFFREMENT_CACHE_TTL_S=$TTL
  -e OPENBAO_ADDR="$BAO" -e OPENBAO_CLE="$OPENBAO_CLE" -e CLES_DATABASE_URL="$CLES_URL"
  --env-file "$PROJET/.secrets/openbao-app.env")
demarrer_app() {
  arreter_app
  cid=$(docker run -d --rm --network host -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" "${DB_ENV[@]}" "${PROTECTION[@]}" \
    -e HTTP_HOST=127.0.0.1 -e HTTP_PORT=$PORT -e TODO_MIGRER=1 -e TODO_REGISTRATION=open -e TODO_MFA_KEY \
    todo-kit-rust:local ./target/debug/server)
  for _ in $(seq 1 40); do curl -sf "$BASE/api/health" >/dev/null 2>&1 && return 0; sleep 0.5; done
  echo "  ✗ serveur injoignable"; docker logs "$cid" 2>&1 | tail -5; return 1
}
accounts() {
  docker run --rm --network host -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" "${DB_ENV[@]}" "${PROTECTION[@]}" \
    todo-kit-rust:local ./target/debug/accounts "$@"
}

JSON=(-H 'Content-Type: application/json')
# Identifiants et cookies par fichier, jamais en argument (comme e2e-smoke).
identifiants() { printf '{"email":"%s","password":"%s"}' "$2" "$3" > "$T/$1.json"; }
session() {
  # Connexion complète, second facteur compris (harness/connexion.py, ADR-009) : l'état du facteur
  # reste à côté des identifiants ($T/$1.json.2fa). Affiche 200, ou le code HTTP du refus.
  if CONNEXION_POSES="$T/$1.poses" python3 -I -B "$ROOT/harness/connexion.py" session "$BASE" "$T/$1.json" > "$T/$1.sortie" 2> "$T/$1.refus"; then
    sed -n 1p "$T/$1.sortie" > "$T/$1.cookie"; sed -n 2p "$T/$1.sortie" > "$T/$1.csrf"; echo 200
  else
    sed -n 's/.*→ \([0-9]*\).*/\1/p' "$T/$1.refus" | grep . || echo refus   # le code HTTP du refus
  fi
}
auth() { curl -s -H "@$T/$1.cookie" -H "@$T/$1.csrf" "${@:2}"; }
titres() { auth "$1" "$BASE/api/todos" | jq -r '[.items[].title] | sort | join(",")'; }
# Code HTTP et nombre de todos rendus : « 200 0 » = réponse saine, rien à lire (pas une erreur muette).
liste() { auth "$1" -o "$T/liste.json" -w '%{http_code}' "$BASE/api/todos"; echo " $(jq '.items | length' "$T/liste.json" 2>/dev/null || echo '?')"; }
creer() { auth "$1" -o /dev/null -w '%{http_code}' -X POST "$BASE/api/todos" "${JSON[@]}" -d "{\"title\":\"$2\"}"; }

identifiants a "a-$(alea 4)@exemple.test" "$(alea)"; identifiants b "b-$(alea 4)@exemple.test" "$(alea)"
COURRIEL_A=$(jq -r .email "$T/a.json")

echo "[1. nouveaux standards : la base ne contient que du chiffré]"
demarrer_app
for p in a b; do curl -s -o /dev/null -X POST "$BASE/api/auth/register" "${JSON[@]}" --data-binary "@$T/$p.json"; done
verifier "sessions A et B" "200 200" "$(session a) $(session b)"
verifier "A et B écrivent" "201 201 201" "$(creer a "secret-a1") $(creer a "secret-a2") $(creer b "secret-b1")"
verifier "chacun relit les siens" "secret-a1,secret-a2 secret-b1" "$(titres a) $(titres b)"
verifier "aucun titre en clair dans la base métier" "3 0" \
  "$(kit_sql_controle "SELECT count(*) FROM todos WHERE title LIKE 'pp1:%'") $(kit_sql_controle "SELECT count(*) FROM todos WHERE title LIKE '%secret%'")"
verifier "aucun courriel en clair : chiffré sous la clé de sa personne, index aveugle" "2 0" \
  "$(kit_sql "SELECT count(*) FROM accounts WHERE email LIKE 'pp1:%' AND email_index LIKE 'vault:v1:%'") $(kit_sql "SELECT count(*) FROM accounts WHERE email LIKE '%@%' OR email_index LIKE '%@%'")"
verifier "la clé d'index vient du dépôt (hmac, sans rotation)" 1 "$(grep -c 'kit-actix-index importée (hmac)' "$T/amorcage.log" || true)"
ID_COMPTE_A=$(auth a "$BASE/api/auth/me" | jq -r .id)
verifier "le compte se relit en clair par l'API seulement" "$COURRIEL_A" "$(auth a "$BASE/api/auth/me" | jq -r .email)"
verifier "le coffre : deux clés enveloppées sous v1" "2 2" \
  "$(sql_cles "SELECT count(*) FROM cles_personnes") $(sql_cles "SELECT count(*) FROM cles_personnes WHERE convert_from(cle_enveloppee, 'UTF8') LIKE 'vault:v1:%'")"
ANCIENNE=$(sql_cles "SELECT convert_from(cle_enveloppee, 'UTF8') FROM cles_personnes ORDER BY cle_id LIMIT 1")

echo "[2. rotation de la clé maîtresse et réenveloppement]"
SOPS_AGE_KEY_FILE="$ID_B" "$ROOT/harness/secrets/cle-maitresse.sh" tourner >/dev/null
operer importer > "$T/import.log" 2>&1 || { cat "$T/import.log"; ko "importer"; }
verifier "la version 2 du dépôt est importée (second détenteur)" 1 "$(grep -c 'kit-actix v2 importée' "$T/import.log" || true)"
bilan=$(accounts rewrap 2>&1 || true)
verifier "accounts rewrap" "réenveloppé : 2/2 clé(s), versions en usage v2..v2" "$bilan"
verifier "le coffre : plus aucune enveloppe v1" 0 "$(sql_cles "SELECT count(*) FROM cles_personnes WHERE convert_from(cle_enveloppee, 'UTF8') LIKE 'vault:v1:%'")"
verifier "rejouable : rien à refaire" "réenveloppé : 0/2 clé(s), versions en usage v2..v2" "$(accounts rewrap 2>&1 || true)"
if operer relever-version 3 >/dev/null 2>&1; then ko "relever au-delà de la dernière version : refus"; else ok "relever au-delà de la dernière version : refus"; fi
operer relever-version 2 > "$T/relever.log" 2>&1 || { cat "$T/relever.log"; ko "relever-version 2"; }
if operer relever-version 1 >/dev/null 2>&1; then ko "redescendre : refus"; else ok "redescendre sous le minimum : refus"; fi
sleep $((TTL + 1))   # le cache a expiré : la relecture passe par OpenBao
verifier "tout se relit sous v2, sans réécrire un seul todo" "secret-a1,secret-a2 secret-b1" "$(titres a) $(titres b)"
set -a; source "$PROJET/.secrets/openbao-app.env"; set +a
jeton=$(curl -s -X POST "$BAO/v1/auth/approle/login" -d "{\"role_id\":\"$OPENBAO_ROLE_ID\",\"secret_id\":\"$OPENBAO_SECRET_ID\"}" | jq -r .auth.client_token)
unset OPENBAO_ROLE_ID OPENBAO_SECRET_ID
code_v1=$(curl -s -o /dev/null -w '%{http_code}' -H "X-Vault-Token: $jeton" -X POST "$BAO/v1/transit/decrypt/kit-actix" -d "{\"ciphertext\":\"$ANCIENNE\"}")
verifier "une enveloppe v1 volée ne s'ouvre plus, même avec l'accès de l'application" 400 "$code_v1"
unset jeton ANCIENNE

echo "[3. droit à l'effacement]"
# Sauvegardes prises AVANT l'effacement : base métier entière, table des clés du coffre. La base
# métier est sauvegardée par le rôle de sauvegarde (ici le superutilisateur de l'image, CNPG :
# postgres) : sous la politique de ligne forcée (ADR-008), le login applicatif n'en lirait aucun todo.
docker exec todo-postgres pg_dump -U todo -d "$KIT_DB" -Fc > "$T/metier.dump"
docker exec todo-postgres pg_dump -U "$CLES_DB" -d "$CLES_DB" --data-only -t cles_personnes > "$T/cles.sql"
cp "$T/a.cookie" "$T/a-avant.cookie"; cp "$T/a.csrf" "$T/a-avant.csrf"   # la session de A, volée avec la base
verifier "sans la phrase de confirmation : refus" 400 "$(auth a -o /dev/null -w '%{http_code}' -X DELETE "$BASE/api/auth/me" "${JSON[@]}" -d '{"confirmation":"oui"}')"
verifier "DELETE /api/auth/me depuis la session de A" 200 "$(auth a -o /dev/null -w '%{http_code}' -X DELETE "$BASE/api/auth/me" "${JSON[@]}" -d '{"confirmation":"effacer mon compte"}')"
verifier "compte et todos de A supprimés" "0 0" \
  "$(kit_sql "SELECT count(*) FROM accounts WHERE id = '$ID_COMPTE_A'") $(kit_sql_controle "SELECT count(*) FROM todos WHERE owner_id = '$ID_COMPTE_A'")"
verifier "clé de A détruite, celle de B intacte" "0 1" \
  "$(sql_cles "SELECT count(*) FROM cles_personnes WHERE personne_id = '$ID_COMPTE_A'") $(sql_cles "SELECT count(*) FROM cles_personnes")"
verifier "destruction journalisée (motif effacement)" 1 "$(sql_cles "SELECT count(*) FROM destructions WHERE motif = 'effacement'")"
journal=$(sql_cles "SELECT row_to_json(d)::text FROM destructions d")
if grep -qF "$COURRIEL_A" <<<"$journal" || grep -qF "$ID_COMPTE_A" <<<"$journal"; then ko "le journal ne nomme personne"; else ok "le journal ne nomme personne (ni courriel ni compte)"; fi
verifier "B relit toujours les siens" "secret-b1" "$(titres b)"

echo "[4. la sauvegarde de la base métier, restaurée, ne rend rien]"
arreter_app
reset_schema
docker exec -i todo-postgres pg_restore -U "$KIT_DB" -d "$KIT_DB" --no-owner < "$T/metier.dump"
verifier "les chiffrés de A sont revenus avec la sauvegarde" 2 "$(kit_sql_controle "SELECT count(*) FROM todos WHERE owner_id = '$ID_COMPTE_A' AND title LIKE 'pp1:%'")"
demarrer_app
verifier "A ne peut plus se connecter : son courriel restauré ne s'ouvre plus" 401 "$(session a)"
verifier "sa session restaurée ne nomme plus personne" 401 "$(auth a-avant -o /dev/null -w '%{http_code}' "$BASE/api/auth/me")"
verifier "et ne relit rien : sa clé n'existe plus" "200 0" "$(liste a-avant)"
session b >/dev/null
verifier "B relit les siens" "secret-b1" "$(titres b)"

echo "[5. la sauvegarde du coffre, restaurée, est corrigée par le journal]"
sql_cles "DELETE FROM cles_personnes" >/dev/null
docker exec -i todo-postgres psql -U "$CLES_DB" -d "$CLES_DB" -q -v ON_ERROR_STOP=1 < "$T/cles.sql" >/dev/null
verifier "la clé de A est revenue avec la sauvegarde" 1 "$(sql_cles "SELECT count(*) FROM cles_personnes WHERE personne_id = '$ID_COMPTE_A'")"
verifier "accounts replay-journal" "replay-journal : 1 ligne(s)" "$(accounts replay-journal 2>&1 || true)"
verifier "elle est de nouveau détruite" 0 "$(sql_cles "SELECT count(*) FROM cles_personnes WHERE personne_id = '$ID_COMPTE_A'")"
sleep $((TTL + 1))
verifier "A ne relit toujours rien, B tout" "200 0 secret-b1" "$(liste a-avant) $(titres b)"

echo "[6. perte totale : tout se reconstruit depuis les sauvegardes et une seule clé age]"
docker exec todo-postgres pg_dump -U todo -d "$KIT_DB" -Fc > "$T/metier-final.dump"   # rôle de sauvegarde (ADR-008)
docker exec todo-postgres pg_dump -U "$CLES_DB" -d "$CLES_DB" -Fc > "$T/cles-final.dump"
journaux_avant=$(docker logs "$cid" 2>&1)
arreter_app
docker rm -f "$NOM_BAO" >/dev/null; docker volume rm "$VOLUME" >/dev/null   # le cluster est perdu
reset_schema
_psql_admin <<SQL
DROP DATABASE IF EXISTS $CLES_DB WITH (FORCE);
CREATE DATABASE $CLES_DB OWNER $CLES_DB;
SQL
verifier "plus rien : ni OpenBao, ni comptes, ni clés" "0 0" \
  "$(docker ps -aq --filter name=$NOM_BAO | wc -l) $(sql_cles "SELECT count(*) FROM pg_tables WHERE tablename = 'cles_personnes'")"
# Reconstruction : un OpenBao neuf, amorcé avec l'identité de SECOURS du second détenteur (b1),
# jamais utilisée jusqu'ici. L'import rend v1 et v2 : on relève de nouveau le minimum à v2.
demarrer_bao
ID_SECOURS="$PROJET/.secrets/age-temporaire/b1.txt"
SOPS_AGE_KEY_FILE="$ID_SECOURS" "$ROOT/harness/secrets/coffre-serveur.sh" reconstruire > "$T/reprise.log" 2>&1 \
  || { cat "$T/reprise.log"; ko "amorçage d'un OpenBao neuf depuis le dépôt"; }
verifier "l'ancienne clé de descellement est archivée, pas écrasée" 1 "$(ls "$PROJET"/.secrets/age-temporaire/descellement.sops.yaml.perdu-* 2>/dev/null | wc -l)"
verifier "clé maîtresse (v1, v2) et clé d'index réimportées depuis le dépôt" "1 1 1" \
  "$(grep -c 'kit-actix v1 importée' "$T/reprise.log" || true) $(grep -c 'kit-actix v2 importée' "$T/reprise.log" || true) $(grep -c 'kit-actix-index importée (hmac)' "$T/reprise.log" || true)"
SOPS_AGE_KEY_FILE="$ID_SECOURS" "$ROOT/harness/secrets/coffre-serveur.sh" relever-version 2 >> "$T/reprise.log" 2>&1 \
  || { cat "$T/reprise.log"; ko "relever-version 2 après la reprise"; }
docker exec -i todo-postgres pg_restore -U "$KIT_DB" -d "$KIT_DB" --no-owner < "$T/metier-final.dump"
docker exec -i todo-postgres pg_restore -U "$CLES_DB" -d "$CLES_DB" --no-owner < "$T/cles-final.dump"
demarrer_app
verifier "B se connecte par son courriel : l'index restauré retrouve son compte" 200 "$(session b)"
verifier "et relit tout" "secret-b1" "$(titres b)"
verifier "son courriel se relit" "$(jq -r .email "$T/b.json")" "$(auth b "$BASE/api/auth/me" | jq -r .email)"
verifier "A, effacé, reste effacé" "401 200 0" "$(session a) $(liste a-avant)"
verifier "B écrit de nouveau" 201 "$(creer b "secret-b2")"

journaux=$(echo "$journaux_avant"; docker logs "$cid" 2>&1; cat "$T"/*.log)
if grep -qE 'secret-(a|b)[0-9]|hvs\.|s\.[A-Za-z0-9]{20,}' <<<"$journaux"; then ko "aucun titre ni jeton dans les journaux"; else ok "aucun titre ni jeton dans les journaux"; fi
if grep -qF "$COURRIEL_A" <<<"$journaux"; then ko "aucun courriel dans les journaux"; else ok "aucun courriel dans les journaux"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "[effacement] 🟢"; else echo "[effacement] 🔴 $echecs échec(s)"; exit 1; fi
