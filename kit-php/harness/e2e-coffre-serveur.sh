#!/usr/bin/env bash
# Gate `coffre-serveur` : OpenBao en mode serveur (stockage persistant, scellé au démarrage), tel
# qu'en production, et le kit servi (vanilla, jeton porteur, TODO_PROTECTION=par-personne) qui s'y
# connecte par AppRole (ADR-002 du kit ; même gate, même nom que kit-actix).
#
#   1. amorçage : stockage vide → initialisé, descellé, clé maîtresse du dépôt importée, AppRole
#      créé, jeton racine révoqué ; la clé de descellement est chiffrée pour les détenteurs ;
#   2. moindre privilège : le jeton de l'application enveloppe et désenveloppe, rien d'autre ;
#   3. l'application lit et écrit par AppRole ; son jeton expire, elle se reconnecte seule ;
#   4. exercice de compromission : accès coupé → 503 dès la requête suivante (PHP ne garde aucune
#      clé entre deux requêtes), aucun libellé ; nouvel accès → les mêmes données se relisent ;
#   5. redémarrage : OpenBao scellé → 503 ; descellé depuis le dépôt → tout se relit ;
#   6. refus : réamorcer un OpenBao initialisé ; aucun secret dans les journaux.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_php_image; ensure_mysql; ensure_cles_db; ensure_secrets_image
PORT_BAO=$((OPENBAO_PORT + 10))
BAO="http://127.0.0.1:$PORT_BAO"; BASE="http://127.0.0.1:8080"
NOM_BAO=todo-php-openbao-serveur; VOLUME=todo-php-openbao-serveur-gate
export OPENBAO_ADDR="$BAO" OPENBAO_CLE=kit-php ROLE_TOKEN_TTL=4s

echecs=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; echecs=$((echecs + 1)); }
verifier() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (attendu « $2 », obtenu « $3 »)"; fi; }

PROJET="$(mktemp -d)"; IDS="$(mktemp -d)"
nettoyer() {
  kit_stop
  docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true
  docker volume rm "$VOLUME" >/dev/null 2>&1 || true
  rm -rf "$PROJET" "$IDS"
}
trap nettoyer EXIT
docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true; docker volume rm "$VOLUME" >/dev/null 2>&1 || true
chmod 755 "$PROJET"; mkdir -p "$PROJET/secrets" "$PROJET/bao"
export KIT_PROJET="$PROJET"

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
  for _ in $(seq 1 60); do curl -s -o /dev/null "$BAO/v1/sys/seal-status" && return 0; sleep 0.5; done
  echo "  ✗ OpenBao serveur injoignable"; docker logs "$NOM_BAO" 2>&1 | tail -5; return 1
}
scelle() { curl -s "$BAO/v1/sys/seal-status" | jq -r .sealed; }

# L'application : accès AppRole par fichier (jamais en argument), coffre de clés dans sa base.
demarrer_app() {
  kit_serve vanilla cqrs --env-file "$(kit_cles_env_file)" --env-file "$PROJET/.secrets/openbao-app.env" \
    -e TODO_PROTECTION=par-personne -e CHIFFREMENT=openbao -e OPENBAO_ADDR="$BAO" -e OPENBAO_CLE="$OPENBAO_CLE"
}
TITRE="appeler le notaire $RANDOM"
ecrire() {
  curl -s -X POST "$BASE/api/todos" -H "@$IDS/a.hdr" -H 'Content-Type: application/json' \
    --data-binary "{\"title\":\"$TITRE\"}" | jq -r .id
}
code_lecture() { curl -s -o /dev/null -w '%{http_code}' "$BASE/api/todos/$1" -H "@$IDS/a.hdr"; }
titre_lu() { curl -s "$BASE/api/todos/$1" -H "@$IDS/a.hdr" | jq -r '.title // "rien"'; }

# Quatre identités jetables (deux par détenteur), comme en production (ADR-002, point 10).
eval "$("$ROOT/harness/secrets/cles-temporaires.sh" 2>/dev/null)"; unset SOPS_AGE_KEY_FILE
TMPA="$PROJET/.secrets/age-temporaire"; DESC="$PROJET/$DESCELLEMENT_FICHIER"
for id in a1 a2 b1 b2; do cp "$TMPA/$id.txt" "$IDS/$id.txt"; done
"$ROOT/harness/secrets/cle-maitresse.sh" creer >/dev/null

echo "[0. clés temporaires]"
verifier "quatre identités jetables, hors du dépôt" "4 700" "$(grep -c '^age1' "$TMPA/destinataires-age.txt") $(stat -c %a "$TMPA")"
cp "$TMPA/destinataires-age.txt" "$PROJET/secrets/destinataires-age.txt"
if CLE_MAITRESSE_DESTINATAIRES=secrets/destinataires-age.txt CLE_MAITRESSE_FICHIER=secrets/x.sops.yaml \
   "$ROOT/harness/secrets/cle-maitresse.sh" creer >/dev/null 2>&1; then ko "clés temporaires vers secrets/ refusées"
else ok "clés temporaires vers secrets/ (versionné) : refus"; fi
verifier "rien n'a été écrit dans secrets/" 0 "$(ls "$PROJET/secrets" | grep -c sops || true)"
if "$ROOT/harness/secrets/cles-temporaires.sh" >/dev/null 2>&1; then ko "pas d'écrasement"; else ok "relancer n'écrase pas les clés temporaires"; fi

echo "[1. amorçage]"
demarrer_bao
verifier "OpenBao serveur démarre scellé, non initialisé" "true false" "$(scelle) $(curl -s "$BAO/v1/sys/init" | jq -r .initialized)"
SOPS_AGE_KEY_FILE="$IDS/a1.txt" "$ROOT/harness/secrets/coffre-serveur.sh" amorcer > "$IDS/amorcage.log" 2>&1 || { cat "$IDS/amorcage.log"; ko "amorcer"; }
verifier "descellé après amorçage" false "$(scelle)"
verifier "clé de descellement chiffrée (SOPS) pour les quatre identités" 4 "$(grep -cE '^\s+(- )?recipient: age1' "$DESC" || true)"
if grep -E '^descellement:' "$DESC" | grep -vq 'ENC\['; then ko "descellement en clair"; else ok "aucune clé de descellement en clair"; fi
verifier "accès de l'application en mode 600" 600 "$(stat -c %a "$PROJET/.secrets/openbao-app.env")"
verifier "clé maîtresse importée depuis le dépôt" 1 "$(grep -c 'kit-php v1 importée' "$IDS/amorcage.log" || true)"

echo "[2. moindre privilège]"
set -a; source "$PROJET/.secrets/openbao-app.env"; set +a
jeton=$(curl -s -X POST "$BAO/v1/auth/approle/login" --data-binary @- <<<"{\"role_id\":\"$OPENBAO_ROLE_ID\",\"secret_id\":\"$OPENBAO_SECRET_ID\"}" | jq -r .auth.client_token)
printf 'X-Vault-Token: %s' "$jeton" > "$IDS/bao.hdr"
appel() { curl -s -o /dev/null -w '%{http_code}' -H "@$IDS/bao.hdr" "$@"; }
verifier "l'application enveloppe une clé" 200 "$(appel -X POST "$BAO/v1/transit/datakey/plaintext/kit-php" -d '{}')"
verifier "l'application ne lit pas la configuration de la clé" 403 "$(appel "$BAO/v1/transit/keys/kit-php")"
verifier "l'application ne tourne pas la clé" 403 "$(appel -X POST "$BAO/v1/transit/keys/kit-php/rotate")"
verifier "l'application ne s'attribue pas de politique" 403 "$(appel -X PUT "$BAO/v1/sys/policies/acl/x" -d '{"policy":""}')"
unset OPENBAO_ROLE_ID OPENBAO_SECRET_ID jeton; rm -f "$IDS/bao.hdr"

echo "[3. l'application par AppRole]"
kit_reset_db >/dev/null; kit_reset_cles_db >/dev/null
demarrer_app
p="$(openssl rand -hex 16)"
printf '%s\n' "$p" | kit_php php bin/account.php create a@exemple.test >/dev/null
printf 'Authorization: Bearer %s' "$(kit_php php bin/account.php token a@exemple.test 2>/dev/null)" > "$IDS/a.hdr"
id=$(ecrire)
verifier "écrit puis relit par AppRole" "$TITRE" "$(titre_lu "$id")"
sleep 5   # le jeton OpenBao (4 s) a expiré
verifier "jeton expiré : reconnexion seule, relecture" "$TITRE" "$(titre_lu "$id")"

echo "[4. exercice de compromission]"
SOPS_AGE_KEY_FILE="$IDS/b2.txt" "$ROOT/harness/secrets/coffre-serveur.sh" couper-acces >/dev/null
reponse=$(curl -s -w '\n%{http_code}' "$BASE/api/todos/$id" -H "@$IDS/a.hdr")
verifier "accès coupé : 503 dès la requête suivante" 503 "$(tail -1 <<<"$reponse")"
# Le corps est un problème RFC 9457 (son champ `title` est celui du problème) : ni libellé, ni chiffré.
verifier "accès coupé : aucun libellé renvoyé" 0 "$(grep -cE 'notaire|pp1:' <<<"$reponse" || true)"
SOPS_AGE_KEY_FILE="$IDS/b2.txt" "$ROOT/harness/secrets/coffre-serveur.sh" nouvel-acces >/dev/null
demarrer_app
verifier "nouvel accès : les mêmes données se relisent" "$TITRE" "$(titre_lu "$id")"

echo "[5. redémarrage scellé]"
docker restart "$NOM_BAO" >/dev/null
for _ in $(seq 1 60); do curl -s -o /dev/null "$BAO/v1/sys/seal-status" && break; sleep 0.5; done
verifier "OpenBao redémarre scellé" true "$(scelle)"
verifier "scellé : 503" 503 "$(code_lecture "$id")"
SOPS_AGE_KEY_FILE="$IDS/a1.txt" "$ROOT/harness/secrets/coffre-serveur.sh" desceller >/dev/null
verifier "descellé depuis le dépôt : relecture" "$TITRE" "$(titre_lu "$id")"

echo "[6. refus et journaux]"
mv "$DESC" "$IDS/d.yaml"
if SOPS_AGE_KEY_FILE="$IDS/a1.txt" "$ROOT/harness/secrets/coffre-serveur.sh" amorcer >/dev/null 2>&1; then ko "réamorcer est refusé"; else ok "réamorcer un OpenBao initialisé est refusé"; fi
mv "$IDS/d.yaml" "$DESC"
secret=$(sed -n 's/^OPENBAO_SECRET_ID=//p' "$PROJET/.secrets/openbao-app.env")
journaux() { docker logs todo-web 2>&1; cat "$ROOT/var/log/"*.log 2>/dev/null || true; cat "$IDS/amorcage.log"; }
verifier "aucun secret AppRole dans les journaux" 0 "$(journaux | grep -cF "$secret" || true)"
verifier "aucun libellé dans les journaux" 0 "$(journaux | grep -cF "$TITRE" || true)"
verifier "aucune clé de descellement affichée" 0 "$(grep -ciE 'keys_base64|root_token|hvs\.|s\.[A-Za-z0-9]{20}' "$IDS/amorcage.log" || true)"

echo "coffre-serveur: $([ "$echecs" -eq 0 ] && echo 🟢 || echo 🔴) ($echecs échecs)"
[ "$echecs" -eq 0 ]
