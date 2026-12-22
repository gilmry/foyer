#!/usr/bin/env bash
# Gate `effacement` : les nouveaux standards (TODO_PROTECTION=par-personne) de bout en bout, contre
# un vrai MySQL (base métier ET coffre de clés séparé, deux logins sans privilège) et un vrai
# OpenBao en mode serveur, le kit servi (vanilla, jeton porteur) connecté par AppRole (ADR-002 du
# kit ; même gate, même nom que kit-actix) :
#   1. la base métier ne contient que du chiffré (libellés), le coffre que des clés enveloppées (v1) ;
#   2. rotation de la clé maîtresse (ADR-002, point 6.2) : tourner, importer, `account.php rewrap`,
#      relever `min_decryption_version` ; tout se relit, une enveloppe v1 volée ne s'ouvre plus,
#      même avec l'accès de l'application ; relever au-delà ou redescendre : refus ;
#   3. droit à l'effacement (`account.php erase`) : clé détruite et journalisée sans donnée
#      personnelle, compte, jetons et tâches supprimés, l'autre personne intacte ;
#   4. sauvegarde de la base métier prise AVANT l'effacement, restaurée : les chiffrés reviennent,
#      rien ne se relit (la clé n'existe plus) ;
#   5. sauvegarde du coffre prise avant, restaurée : la clé revient, `account.php replay-journal` la
#      détruit de nouveau ;
#   6. perte totale (OpenBao, base métier, coffre de clés) : depuis les deux sauvegardes, le dépôt
#      et **une seule** clé age de secours, tout se reconstruit ; l'index du courriel aussi (même
#      clé d'index, importée du dépôt) ;
#   7. `account.php protect-existing` (rétrofit) : un compte et une tâche hérités en clair sont
#      protégés, courriel compris ; rejouable ;
#   8. `account.php renew-keys` (clé exposée) : nouvelle clé, tâches ET courriel réécrits dessous,
#      ancienne clé détruite et journalisée ; la personne se retrouve et relit tout.
# Le courriel est chiffré sous la clé de sa personne et retrouvé par son index aveugle (ADR-002,
# point 11, SEC-K49). Écart avec kit-actix : l'effacement passe par la ligne de commande, pas par l'API.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_php_image; ensure_mysql; ensure_cles_db; ensure_secrets_image
PORT_BAO=$((OPENBAO_PORT + 11))
BAO="http://127.0.0.1:$PORT_BAO"; BASE="http://127.0.0.1:8080"
NOM_BAO=todo-php-openbao-effacement; VOLUME=todo-php-openbao-effacement-gate
export OPENBAO_ADDR="$BAO" OPENBAO_CLE=kit-php

echecs=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; echecs=$((echecs + 1)); }
verifier() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (attendu « $2 », obtenu « $3 »)"; fi; }

PROJET="$(mktemp -d)"; T="$(mktemp -d)"; chmod 700 "$T"
nettoyer() {
  kit_stop
  docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true
  docker volume rm "$VOLUME" >/dev/null 2>&1 || true
  rm -rf "$PROJET" "$T"
}
trap nettoyer EXIT
docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true; docker volume rm "$VOLUME" >/dev/null 2>&1 || true
chmod 755 "$PROJET"; mkdir -p "$PROJET/secrets" "$PROJET/bao"
export KIT_PROJET="$PROJET"

# Lectures et sauvegardes par l'administrateur du MySQL du harnais (l'application n'y a pas droit).
sql() { docker exec todo-mysql mysql -uroot -proot -N -B -e "$1" 2>/dev/null; }
sauver() { docker exec todo-mysql mysqldump -uroot -proot --single-transaction "$@" 2>/dev/null; }
restaurer() { docker exec -i todo-mysql mysql -uroot -proot "$1" 2>/dev/null; }

cat > "$PROJET/bao/config.hcl" <<'EOF'
storage "file" { path = "/openbao/file" }
listener "tcp" {
  address     = "0.0.0.0:8200"
  tls_disable = true   # gate local sur 127.0.0.1 ; en production, TLS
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

# Clés age jetables (ADR-002, point 10) ; amorçage du coffre en mode serveur.
eval "$("$ROOT/harness/secrets/cles-temporaires.sh" 2>/dev/null)"; unset SOPS_AGE_KEY_FILE
ID_A="$PROJET/.secrets/age-temporaire/a1.txt"; ID_B="$PROJET/.secrets/age-temporaire/b2.txt"
"$ROOT/harness/secrets/cle-maitresse.sh" creer >/dev/null
SOPS_AGE_KEY_FILE="$ID_A" "$ROOT/harness/secrets/coffre-serveur.sh" amorcer > "$T/amorcage.log" 2>&1 \
  || { cat "$T/amorcage.log"; echo "  ✗ amorçage"; exit 1; }
operer() { SOPS_AGE_KEY_FILE="$ID_B" "$ROOT/harness/secrets/coffre-serveur.sh" "$@"; }

PROTECTION="--env-file $(kit_cles_env_file) --env-file $PROJET/.secrets/openbao-app.env -e TODO_PROTECTION=par-personne -e CHIFFREMENT=openbao -e OPENBAO_ADDR=$BAO -e OPENBAO_CLE=$OPENBAO_CLE"
demarrer_app() {
  # shellcheck disable=SC2086
  kit_serve vanilla cqrs $PROTECTION
}
compte() { KIT_RUN_ENV="$PROTECTION" kit_php php bin/account.php "$@"; }

auth() { curl -s -H "@$T/$1.hdr" "${@:2}"; }
titres() { auth "$1" "$BASE/api/todos" | jq -r '[.[].title] | sort | join(",")'; }
# Code HTTP et nombre de tâches rendues : « 200 0 » = réponse saine, rien à lire (pas une erreur muette).
liste() { auth "$1" -o "$T/liste.json" -w '%{http_code}' "$BASE/api/todos"; echo " $(jq 'length' "$T/liste.json" 2>/dev/null || echo '?')"; }
creer() { auth "$1" -o /dev/null -w '%{http_code}' -X POST "$BASE/api/todos" -H 'Content-Type: application/json' --data-binary "{\"title\":\"$2\"}"; }

COURRIEL_A="a-$RANDOM@exemple.test"; COURRIEL_B="b-$RANDOM@exemple.test"

echo "[1. nouveaux standards : la base ne contient que du chiffré]"
kit_reset_db >/dev/null; kit_reset_cles_db >/dev/null
demarrer_app
for p in a b; do
  c=$([ "$p" = a ] && echo "$COURRIEL_A" || echo "$COURRIEL_B")
  openssl rand -hex 16 | compte create "$c" >/dev/null
  # Le courriel est chiffré : l'identifiant de A se lit quand il est le seul compte.
  [ "$p" = a ] && ID_COMPTE_A=$(sql "SELECT id FROM todo.accounts")
  printf 'Authorization: Bearer %s' "$(compte token "$c" 2>/dev/null)" > "$T/$p.hdr"
done
verifier "SEC-K49 aucun courriel en clair : chiffré sous la clé de sa personne, index aveugle" "2 0" \
  "$(sql "SELECT count(*) FROM todo.accounts WHERE email LIKE 'pp1:%' AND email_index LIKE 'vault:v1:%'") $(sql "SELECT count(*) FROM todo.accounts WHERE email LIKE '%@%' OR email_index LIKE '%@%'")"
verifier "le compte se retrouve par son courriel (index aveugle), jeton délivré" 1 "$(compte token "$COURRIEL_A" 2>/dev/null | grep -c '^kit_' || true)"
verifier "A et B écrivent" "201 201 201" "$(creer a "secret-a1") $(creer a "secret-a2") $(creer b "secret-b1")"
verifier "chacun relit les siens" "secret-a1,secret-a2 secret-b1" "$(titres a) $(titres b)"
verifier "aucun libellé en clair dans la base métier" "3 0" \
  "$(sql "SELECT count(*) FROM todo.todos_lignes WHERE title LIKE 'pp1:%'") $(sql "SELECT count(*) FROM todo.todos_lignes WHERE title LIKE '%secret%'")"
verifier "le coffre : deux clés enveloppées sous v1" "2 2" \
  "$(sql "SELECT count(*) FROM todo_cles.cles_personnes") $(sql "SELECT count(*) FROM todo_cles.cles_personnes WHERE cle_enveloppee LIKE 'vault:v1:%'")"
ANCIENNE=$(sql "SELECT cle_enveloppee FROM todo_cles.cles_personnes ORDER BY cle_id LIMIT 1")

echo "[2. rotation de la clé maîtresse et réenveloppement]"
SOPS_AGE_KEY_FILE="$ID_B" "$ROOT/harness/secrets/cle-maitresse.sh" tourner >/dev/null
operer importer > "$T/import.log" 2>&1 || { cat "$T/import.log"; ko "importer"; }
verifier "la version 2 du dépôt est importée (second détenteur)" 1 "$(grep -c 'kit-php v2 importée' "$T/import.log" || true)"
verifier "account.php rewrap" "réenveloppé : 2/2 clé(s), versions en usage v2..v2" "$(compte rewrap 2>&1 || true)"
verifier "le coffre : plus aucune enveloppe v1" 0 "$(sql "SELECT count(*) FROM todo_cles.cles_personnes WHERE cle_enveloppee LIKE 'vault:v1:%'")"
verifier "rejouable : rien à refaire" "réenveloppé : 0/2 clé(s), versions en usage v2..v2" "$(compte rewrap 2>&1 || true)"
if operer relever-version 3 >/dev/null 2>&1; then ko "relever au-delà de la dernière version : refus"; else ok "relever au-delà de la dernière version : refus"; fi
operer relever-version 2 > "$T/relever.log" 2>&1 || { cat "$T/relever.log"; ko "relever-version 2"; }
if operer relever-version 1 >/dev/null 2>&1; then ko "redescendre : refus"; else ok "redescendre sous le minimum : refus"; fi
verifier "tout se relit sous v2, sans réécrire une seule tâche" "secret-a1,secret-a2 secret-b1" "$(titres a) $(titres b)"
set -a; source "$PROJET/.secrets/openbao-app.env"; set +a
jeton=$(curl -s -X POST "$BAO/v1/auth/approle/login" --data-binary @- <<<"{\"role_id\":\"$OPENBAO_ROLE_ID\",\"secret_id\":\"$OPENBAO_SECRET_ID\"}" | jq -r .auth.client_token)
unset OPENBAO_ROLE_ID OPENBAO_SECRET_ID
printf 'X-Vault-Token: %s' "$jeton" > "$T/bao.hdr"; unset jeton
code_v1=$(curl -s -o /dev/null -w '%{http_code}' -H "@$T/bao.hdr" -X POST "$BAO/v1/transit/decrypt/kit-php" --data-binary "{\"ciphertext\":\"$ANCIENNE\"}")
verifier "une enveloppe v1 volée ne s'ouvre plus, même avec l'accès de l'application" 400 "$code_v1"
rm -f "$T/bao.hdr"; unset ANCIENNE

echo "[3. droit à l'effacement]"
# Sauvegardes prises AVANT l'effacement : base métier entière, table des clés du coffre.
sauver todo > "$T/metier.sql"
sauver --no-create-info todo_cles cles_personnes > "$T/cles.sql"
cp "$T/a.hdr" "$T/a-avant.hdr"   # le jeton de A, volé avec la base
verifier "account.php erase" "effacé : 1 clé(s) détruite(s), 2 tâche(s), compte supprimé" "$(compte erase "$COURRIEL_A" 2>&1 || true)"
verifier "compte, jetons et tâches de A supprimés" "0 0 0" \
  "$(sql "SELECT count(*) FROM todo.accounts WHERE id = '$ID_COMPTE_A'") $(sql "SELECT count(*) FROM todo.access_tokens WHERE account_id = '$ID_COMPTE_A'") $(sql "SELECT count(*) FROM todo.todos_lignes WHERE owner_id = '$ID_COMPTE_A'")"
verifier "le jeton de A ne sert plus" 401 "$(auth a -o /dev/null -w '%{http_code}' "$BASE/api/todos")"
verifier "clé de A détruite, celle de B intacte" "0 1" \
  "$(sql "SELECT count(*) FROM todo_cles.cles_personnes WHERE personne_id = '$ID_COMPTE_A'") $(sql "SELECT count(*) FROM todo_cles.cles_personnes")"
verifier "destruction journalisée (motif effacement)" 1 "$(sql "SELECT count(*) FROM todo_cles.destructions WHERE motif = 'effacement'")"
journal=$(sql "SELECT * FROM todo_cles.destructions")
if grep -qF "$COURRIEL_A" <<<"$journal" || grep -qF "$ID_COMPTE_A" <<<"$journal"; then ko "le journal ne nomme personne"; else ok "le journal ne nomme personne (ni courriel ni compte)"; fi
verifier "rejouer l'effacement : compte inconnu" 1 "$(compte erase "$COURRIEL_A" >/dev/null 2>&1; echo $?)"
verifier "B relit toujours les siens" "secret-b1" "$(titres b)"

echo "[4. la sauvegarde de la base métier, restaurée, ne rend rien]"
kit_reset_db >/dev/null
restaurer todo < "$T/metier.sql"
verifier "les chiffrés de A sont revenus avec la sauvegarde" 2 "$(sql "SELECT count(*) FROM todo.todos_lignes WHERE owner_id = '$ID_COMPTE_A' AND title LIKE 'pp1:%'")"
verifier "SEC-K49 son jeton restauré n'ouvre plus rien : son compte, sous une clé détruite, est introuvable" 401 "$(auth a-avant -o /dev/null -w '%{http_code}' "$BASE/api/todos")"
verifier "lire une de ses tâches : refusé" 401 "$(auth a-avant -o /dev/null -w '%{http_code}' "$BASE/api/todos/$(sql "SELECT id FROM todo.todos_lignes WHERE owner_id = '$ID_COMPTE_A' LIMIT 1")")"
verifier "B relit les siens" "secret-b1" "$(titres b)"
verifier "SEC-K49 A est introuvable par son courriel restauré : sa clé n'existe plus" 1 "$(compte token "$COURRIEL_A" >/dev/null 2>&1; echo $?)"

echo "[5. la sauvegarde du coffre, restaurée, est corrigée par le journal]"
sql "DELETE FROM todo_cles.cles_personnes" >/dev/null
restaurer todo_cles < "$T/cles.sql"
verifier "la clé de A est revenue avec la sauvegarde" 1 "$(sql "SELECT count(*) FROM todo_cles.cles_personnes WHERE personne_id = '$ID_COMPTE_A'")"
verifier "account.php replay-journal" "replay-journal : 1 ligne(s)" "$(compte replay-journal 2>&1 || true)"
verifier "elle est de nouveau détruite" 0 "$(sql "SELECT count(*) FROM todo_cles.cles_personnes WHERE personne_id = '$ID_COMPTE_A'")"
verifier "rejouable : rien à refaire" "replay-journal : 0 ligne(s)" "$(compte replay-journal 2>&1 || true)"
verifier "B relit tout" "secret-b1" "$(titres b)"

echo "[6. perte totale : tout se reconstruit depuis les sauvegardes et une seule clé age]"
sauver todo > "$T/metier-final.sql"
sauver todo_cles > "$T/cles-final.sql"
journaux_avant=$(docker logs todo-web 2>&1)
kit_stop
docker rm -f "$NOM_BAO" >/dev/null; docker volume rm "$VOLUME" >/dev/null   # le cluster est perdu
sql "DROP DATABASE todo; CREATE DATABASE todo CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; DROP DATABASE todo_cles; CREATE DATABASE todo_cles CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;" >/dev/null
verifier "plus rien : ni OpenBao, ni tâches, ni clés" "0 0 0" \
  "$(docker ps -aq --filter name="^$NOM_BAO\$" | wc -l | tr -d ' ') $(sql "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'todo'") $(sql "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'todo_cles'")"
# Reconstruction : un OpenBao neuf, amorcé avec l'identité de SECOURS du second détenteur (b1),
# jamais utilisée jusqu'ici. L'import rend v1 et v2 : on relève de nouveau le minimum à v2.
demarrer_bao
ID_SECOURS="$PROJET/.secrets/age-temporaire/b1.txt"
SOPS_AGE_KEY_FILE="$ID_SECOURS" "$ROOT/harness/secrets/coffre-serveur.sh" reconstruire > "$T/reprise.log" 2>&1 \
  || { cat "$T/reprise.log"; ko "amorçage d'un OpenBao neuf depuis le dépôt"; }
verifier "l'ancienne clé de descellement est archivée, pas écrasée" 1 "$(ls "$PROJET"/.secrets/age-temporaire/descellement.sops.yaml.perdu-* 2>/dev/null | wc -l | tr -d ' ')"
verifier "clé maîtresse (v1, v2) réimportée depuis le dépôt" "1 1" \
  "$(grep -c 'kit-php v1 importée' "$T/reprise.log" || true) $(grep -c 'kit-php v2 importée' "$T/reprise.log" || true)"
SOPS_AGE_KEY_FILE="$ID_SECOURS" "$ROOT/harness/secrets/coffre-serveur.sh" relever-version 2 >> "$T/reprise.log" 2>&1 \
  || { cat "$T/reprise.log"; ko "relever-version 2 après la reprise"; }
restaurer todo < "$T/metier-final.sql"
restaurer todo_cles < "$T/cles-final.sql"
# Les GRANT des logins portent sur le nom des bases : ils survivent à leur recréation.
demarrer_app
verifier "B relit tout, avec son jeton restauré" "secret-b1" "$(titres b)"
verifier "A, effacé, reste effacé" "401" "$(auth a-avant -o /dev/null -w '%{http_code}' "$BASE/api/todos")"
verifier "B écrit de nouveau" 201 "$(creer b "secret-b2")"
verifier "et relit" "secret-b1,secret-b2" "$(titres b)"
verifier "SEC-K49 B se retrouve par son courriel : la clé d'index restaurée rend le même index" 1 "$(compte token "$COURRIEL_B" 2>/dev/null | grep -c '^kit_' || true)"
printf 'Authorization: Bearer %s' "$(compte token "$COURRIEL_B" 2>/dev/null)" > "$T/b.hdr"

echo "[7. protect-existing : les valeurs héritées en clair sont protégées, courriel compris]"
COURRIEL_C="c-$RANDOM@exemple.test"
openssl rand -hex 16 | kit_php php bin/account.php create "$COURRIEL_C" >/dev/null   # anciens standards : en clair
ID_C=$(sql "SELECT id FROM todo.accounts WHERE email = '$COURRIEL_C'")
sql "INSERT INTO todo.todos_lignes (id, owner_id, title, done, created_at, updated_at) VALUES (UUID(), '$ID_C', 'herite-c', 0, NOW(), NOW())" >/dev/null
verifier "C est hérité en clair (courriel, index, tâche)" "1 1" \
  "$(sql "SELECT count(*) FROM todo.accounts WHERE id = '$ID_C' AND email = email_index AND email LIKE '%@%'") $(sql "SELECT count(*) FROM todo.todos_lignes WHERE owner_id = '$ID_C' AND title = 'herite-c'")"
# Trois personnes : A (sa ligne revenue avec la sauvegarde, sous une clé détruite, illisible), B, C.
verifier "account.php protect-existing" "protect-existing : 3 personne(s), 1 tâche(s), 1 courriel(s) protégé(s)" "$(compte protect-existing 2>&1 || true)"
verifier "le courriel de C est chiffré et indexé à l'aveugle, sa tâche chiffrée" "1 1" \
  "$(sql "SELECT count(*) FROM todo.accounts WHERE id = '$ID_C' AND email LIKE 'pp1:%' AND email_index LIKE 'vault:v1:%'") $(sql "SELECT count(*) FROM todo.todos_lignes WHERE owner_id = '$ID_C' AND title LIKE 'pp1:%'")"
printf 'Authorization: Bearer %s' "$(compte token "$COURRIEL_C" 2>/dev/null)" > "$T/c.hdr"
verifier "C se retrouve par son courriel et relit sa tâche" "herite-c" "$(titres c)"
verifier "rejouable : rien à refaire" "protect-existing : 3 personne(s), 0 tâche(s), 0 courriel(s) protégé(s)" "$(compte protect-existing 2>&1 || true)"

echo "[8. renew-keys : nouvelle clé, tâches et courriel réécrits, ancienne clé détruite]"
ID_B=$(sql "SELECT owner_id FROM todo.todos_lignes WHERE owner_id <> '$ID_C' AND owner_id <> '$ID_COMPTE_A' LIMIT 1")
CLE_B_AVANT=$(sql "SELECT cle_id FROM todo_cles.cles_personnes WHERE personne_id = '$ID_B'")
verifier "account.php renew-keys" "renew-keys : 1 personne(s), 2 tâche(s) réécrite(s), 1 ancienne(s) clé(s) détruite(s)" "$(compte renew-keys "$COURRIEL_B" 2>&1 || true)"
CLE_B_APRES=$(sql "SELECT cle_id FROM todo_cles.cles_personnes WHERE personne_id = '$ID_B'")
if [ -n "$CLE_B_APRES" ] && [ "$CLE_B_APRES" != "$CLE_B_AVANT" ]; then ok "une seule clé pour B, et c'est une nouvelle"; else ko "une seule clé pour B, et c'est une nouvelle"; fi
verifier "tâches et courriel de B sous la nouvelle clé" "2 1" \
  "$(sql "SELECT count(*) FROM todo.todos_lignes WHERE owner_id = '$ID_B' AND title LIKE 'pp1:$CLE_B_APRES:%'") $(sql "SELECT count(*) FROM todo.accounts WHERE id = '$ID_B' AND email LIKE 'pp1:$CLE_B_APRES:%'")"
verifier "ancienne clé journalisée (motif compromission)" 1 "$(sql "SELECT count(*) FROM todo_cles.destructions WHERE motif = 'compromission'")"
verifier "B se retrouve par son courriel après le renouvellement" 1 "$(compte token "$COURRIEL_B" 2>/dev/null | grep -c '^kit_' || true)"
verifier "B relit tout" "secret-b1,secret-b2" "$(titres b)"
verifier "C n'est pas touchée" "herite-c" "$(titres c)"

journaux=$(echo "$journaux_avant"; docker logs todo-web 2>&1; cat "$ROOT/var/log/"*.log 2>/dev/null || true; cat "$T"/*.log)
if grep -qE 'secret-(a|b)[0-9]|hvs\.|s\.[A-Za-z0-9]{20,}' <<<"$journaux"; then ko "aucun libellé ni jeton dans les journaux"; else ok "aucun libellé ni jeton dans les journaux"; fi
if grep -qF "$COURRIEL_A" <<<"$journaux" || grep -qF "$COURRIEL_B" <<<"$journaux" || grep -qF "$COURRIEL_C" <<<"$journaux"; then ko "aucun courriel dans les journaux"; else ok "aucun courriel dans les journaux"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "[effacement] 🟢"; else echo "[effacement] 🔴 $echecs échec(s)"; exit 1; fi
