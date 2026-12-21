#!/usr/bin/env bash
# Gate `coffre-serveur` : OpenBao en mode serveur (stockage persistant, scellé au démarrage), tel
# qu'en production, et l'application qui s'y connecte par AppRole (ADR-002).
#
#   1. amorçage : stockage vide → initialisé, descellé, clé maîtresse du dépôt importée, AppRole
#      créé, jeton racine révoqué ; la clé de descellement est chiffrée pour les détenteurs ;
#   2. moindre privilège : le jeton de l'application enveloppe et désenveloppe, rien d'autre ;
#   3. l'application lit et écrit par AppRole ; son jeton expire, elle se reconnecte seule ;
#   4. exercice de compromission : accès coupé → 503 en moins du TTL du cache, aucun champ ;
#      nouvel accès → les mêmes données se relisent ;
#   5. redémarrage : OpenBao scellé → 503 ; descellé depuis le dépôt → tout se relit ;
#   6. refus : réamorcer un OpenBao initialisé ; aucun secret dans les journaux.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_rust_image; ensure_postgres; ensure_secrets_image
PORT_BAO=$((OPENBAO_PORT + 10)); PORT="${KIT_MESURE_PORT:-18081}"
BAO="http://127.0.0.1:$PORT_BAO"; BASE="http://127.0.0.1:$PORT"
NOM_BAO=todo-openbao-serveur; VOLUME=todo-openbao-serveur-gate; TTL=2
export OPENBAO_ADDR="$BAO" OPENBAO_CLE=kit-actix ROLE_TOKEN_TTL=4s

echecs=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; echecs=$((echecs + 1)); }
verifier() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (attendu « $2 », obtenu « $3 »)"; fi; }

PROJET="$(mktemp -d)"; IDS="$(mktemp -d)"; cid=""
arreter_app() { [ -n "$cid" ] && docker stop "$cid" >/dev/null 2>&1 || true; cid=""; }
nettoyer() {
  arreter_app
  docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true
  docker volume rm "$VOLUME" >/dev/null 2>&1 || true
  rm -rf "$PROJET" "$IDS"
}
trap nettoyer EXIT
nettoyer_volume_precedent() { docker rm -f "$NOM_BAO" >/dev/null 2>&1 || true; docker volume rm "$VOLUME" >/dev/null 2>&1 || true; }
nettoyer_volume_precedent
chmod 755 "$PROJET"; mkdir -p "$PROJET/secrets" "$PROJET/bao"
export KIT_PROJET="$PROJET"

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
  for _ in $(seq 1 60); do curl -s -o /dev/null "$BAO/v1/sys/seal-status" && return 0; sleep 0.5; done
  echo "  ✗ OpenBao serveur injoignable"; docker logs "$NOM_BAO" 2>&1 | tail -5; return 1
}
scelle() { curl -s "$BAO/v1/sys/seal-status" | jq -r .sealed; }

docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" todo-kit-rust:local cargo build --quiet --bin server
# Second facteur exigé (ADR-009) : clé d'instance tirée pour ce passage, par l'environnement.
TODO_MFA_KEY="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"; export TODO_MFA_KEY
reset_schema_mesure

demarrer_app() {
  arreter_app
  cid=$(docker run -d --rm --network host -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" "${DB_ENV[@]}" \
    -e HTTP_HOST=127.0.0.1 -e HTTP_PORT=$PORT \
    -e CHIFFREMENT=openbao-cache -e CHIFFREMENT_CACHE_TTL_S=$TTL \
    -e OPENBAO_ADDR="$BAO" -e OPENBAO_CLE="$OPENBAO_CLE" --env-file "$PROJET/.secrets/openbao-app.env" \
    -e TODO_MFA_KEY todo-kit-rust:local ./target/debug/server)
  for _ in $(seq 1 40); do curl -sf "$BASE/api/mesure/compteurs" >/dev/null 2>&1 && return 0; sleep 0.5; done
  echo "  ✗ serveur injoignable"; docker logs "$cid" 2>&1 | tail -5; return 1
}
NOM="Ada Lovelace"; COURRIEL="ada@exemple.invalid"; TEL="+32 2 000 00 00"
ecrire() {
  curl -s -X POST "$BASE/api/personnes" -H 'Content-Type: application/json' \
    -d "{\"nom\":\"$NOM\",\"courriel\":\"$COURRIEL\",\"telephone\":\"$TEL\"}" | jq -r .id
}
code_lecture() { curl -s -o /dev/null -w '%{http_code}' "$BASE/api/personnes/$1"; }
nom_lu() { curl -s "$BASE/api/personnes/$1" | jq -r '.nom // "rien"'; }

# Quatre identités jetables (deux par détenteur), comme en production (ADR-002).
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
verifier "clé maîtresse importée depuis le dépôt" 1 "$(grep -c 'kit-actix v1 importée' "$IDS/amorcage.log" || true)"

echo "[2. moindre privilège]"
set -a; source "$PROJET/.secrets/openbao-app.env"; set +a
jeton=$(curl -s -X POST "$BAO/v1/auth/approle/login" -d "{\"role_id\":\"$OPENBAO_ROLE_ID\",\"secret_id\":\"$OPENBAO_SECRET_ID\"}" | jq -r .auth.client_token)
appel() { curl -s -o /dev/null -w '%{http_code}' -H "X-Vault-Token: $jeton" "$@"; }
verifier "l'application enveloppe une clé" 200 "$(appel -X POST "$BAO/v1/transit/datakey/plaintext/kit-actix" -d '{}')"
verifier "l'application ne lit pas la configuration de la clé" 403 "$(appel "$BAO/v1/transit/keys/kit-actix")"
verifier "l'application ne tourne pas la clé" 403 "$(appel -X POST "$BAO/v1/transit/keys/kit-actix/rotate")"
verifier "l'application ne s'attribue pas de politique" 403 "$(appel -X PUT "$BAO/v1/sys/policies/acl/x" -d '{"policy":""}')"
unset OPENBAO_ROLE_ID OPENBAO_SECRET_ID jeton

echo "[3. l'application par AppRole]"
demarrer_app
id=$(ecrire)
verifier "écrit puis relit par AppRole" "$NOM" "$(nom_lu "$id")"
sleep 6   # le jeton (4 s) et le cache (2 s) ont expiré
verifier "jeton expiré : reconnexion seule, relecture" "$NOM" "$(nom_lu "$id")"

echo "[4. exercice de compromission]"
SOPS_AGE_KEY_FILE="$IDS/b2.txt" "$ROOT/harness/secrets/coffre-serveur.sh" couper-acces >/dev/null
sleep $((TTL + 1))
reponse=$(curl -s -w '\n%{http_code}' "$BASE/api/personnes/$id")
verifier "accès coupé : 503 en moins du TTL du cache" 503 "$(tail -1 <<<"$reponse")"
verifier "accès coupé : aucun champ renvoyé" 0 "$(grep -cE 'Ada|exemple\.invalid|"nom"' <<<"$reponse" || true)"
SOPS_AGE_KEY_FILE="$IDS/b2.txt" "$ROOT/harness/secrets/coffre-serveur.sh" nouvel-acces >/dev/null
demarrer_app
verifier "nouvel accès : les mêmes données se relisent" "$NOM" "$(nom_lu "$id")"

echo "[5. redémarrage scellé]"
docker restart "$NOM_BAO" >/dev/null
for _ in $(seq 1 60); do curl -s -o /dev/null "$BAO/v1/sys/seal-status" && break; sleep 0.5; done
verifier "OpenBao redémarre scellé" true "$(scelle)"
sleep $((TTL + 1))
verifier "scellé : 503" 503 "$(code_lecture "$id")"
SOPS_AGE_KEY_FILE="$IDS/a1.txt" "$ROOT/harness/secrets/coffre-serveur.sh" desceller >/dev/null
verifier "descellé depuis le dépôt : relecture" "$NOM" "$(nom_lu "$id")"

echo "[6. refus et journaux]"
mv "$DESC" "$IDS/d.yaml"
if SOPS_AGE_KEY_FILE="$IDS/a1.txt" "$ROOT/harness/secrets/coffre-serveur.sh" amorcer >/dev/null 2>&1; then ko "réamorcer est refusé"; else ok "réamorcer un OpenBao initialisé est refusé"; fi
mv "$IDS/d.yaml" "$DESC"
secret=$(sed -n 's/^OPENBAO_SECRET_ID=//p' "$PROJET/.secrets/openbao-app.env")
fuites=$( { docker logs "$cid" 2>&1; cat "$IDS/amorcage.log"; } | grep -cF "$secret" || true)
verifier "aucun secret AppRole dans les journaux" 0 "$fuites"
verifier "aucune clé de descellement affichée" 0 "$(grep -ciE 'keys_base64|root_token|hvs\.|s\.[A-Za-z0-9]{20}' "$IDS/amorcage.log" || true)"

echo "coffre-serveur: $([ "$echecs" -eq 0 ] && echo 🟢 || echo 🔴) ($echecs échecs)"
[ "$echecs" -eq 0 ]
