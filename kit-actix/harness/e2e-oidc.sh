#!/usr/bin/env bash
# Gate `e2e-oidc` — identité DÉLÉGUÉE (TODO_IDENTITE=oidc) prouvée contre un vrai fournisseur
# OpenID Connect : Keycloak (image publique figée) en mode dev, sur 127.0.0.1, sans navigateur.
#
# Le royaume, le secret du client et les mots de passe sont TIRÉS à chaque exécution et écrits
# dans un répertoire temporaire à droits restreints : rien de tout cela n'est versionné.
# Parcours : redirection vers le fournisseur (code + PKCE S256), formulaire du fournisseur, retour,
# session locale (les mêmes cookies que le mode interne), puis les refus : retour rejoué, état
# forgé, courriel non vérifié, fournisseur injoignable, routes par mot de passe fermées, et jamais
# de rattachement par courriel à un compte interne.
# Joué sur les DEUX adaptateurs HTTP (TODO_HTTP=actix puis axum), comme kit-fastapi sur FastAPI et
# Starlette : base remise à zéro et Keycloak relancé (même royaume) entre les deux passages.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_rust_image; ensure_postgres
T="$(mktemp -d)"; chmod 755 "$T"   # lisible par l'utilisateur de l'image Keycloak (royaume monté)
cid=""; kc=""
nettoyer() {
  [ -n "$cid" ] && docker stop "$cid" >/dev/null 2>&1
  [ -n "$kc" ] && docker stop "$kc" >/dev/null 2>&1
  rm -rf "$T"; return 0
}
trap nettoyer EXIT
alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

BASE="http://127.0.0.1:8080"
KC="http://127.0.0.1:$KEYCLOAK_PORT"
ISSUER="$KC/realms/kit"
SECRET_CLIENT="$(alea 24)"; MDP_ALICE="$(alea)"; MDP_BOB="$(alea)"
ALICE="alice-$(alea 3)@exemple.test"; BOB="bob-$(alea 3)@exemple.test"

mkdir -p "$T/royaume"
cat > "$T/royaume/kit.json" <<JSON
{
  "realm": "kit", "enabled": true, "sslRequired": "none",
  "clients": [{
    "clientId": "todo-kit", "enabled": true, "protocol": "openid-connect",
    "publicClient": false, "clientAuthenticatorType": "client-secret", "secret": "$SECRET_CLIENT",
    "standardFlowEnabled": true, "directAccessGrantsEnabled": false, "implicitFlowEnabled": false,
    "redirectUris": ["$BASE/api/auth/oidc/callback"], "webOrigins": [],
    "attributes": { "pkce.code.challenge.method": "S256", "post.logout.redirect.uris": "$BASE/" }
  }],
  "users": [
    { "username": "alice", "email": "$ALICE", "emailVerified": true, "enabled": true,
      "firstName": "Alice", "lastName": "Essai",
      "credentials": [{ "type": "password", "value": "$MDP_ALICE", "temporary": false }] },
    { "username": "bob", "email": "$BOB", "emailVerified": false, "enabled": true,
      "firstName": "Bob", "lastName": "Essai",
      "credentials": [{ "type": "password", "value": "$MDP_BOB", "temporary": false }] }
  ]
}
JSON
chmod 644 "$T/royaume/kit.json"
printf 'OIDC_CLIENT_SECRET=%s\n' "$SECRET_CLIENT" > "$T/oidc.env"

demarrer_keycloak() {
  echo "[kit] Keycloak (mode dev) sur $KC…" >&2
  kc=$(docker run -d --rm --network host -v "$T/royaume":/opt/keycloak/data/import:ro "$KEYCLOAK_IMAGE" \
    start-dev --import-realm --http-host=127.0.0.1 --http-port="$KEYCLOAK_PORT")
  for _ in $(seq 1 180); do curl -sf "$ISSUER/.well-known/openid-configuration" >/dev/null 2>&1 && break; sleep 1; done
  curl -sf "$ISSUER/.well-known/openid-configuration" >/dev/null || { echo "[kit] Keycloak n'a pas démarré à temps" >&2; exit 1; }
}

# Le serveur du kit, adaptateur HTTP $1 (actix|axum), sur une base remise à zéro.
demarrer_serveur() {
  reset_schema
  cid=$(docker run -d --rm --network host -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" "${DB_ENV[@]}" \
    --env-file "$T/oidc.env" \
    -e HTTP_HOST=127.0.0.1 -e HTTP_PORT=8080 -e TODO_MIGRER=1 -e TODO_ENV=development -e TODO_HTTP="$1" \
    -e TODO_IDENTITE=oidc -e OIDC_ISSUER="$ISSUER" -e OIDC_CLIENT_ID=todo-kit \
    -e OIDC_REDIRECT_URI="$BASE/api/auth/oidc/callback" \
    todo-kit-rust:local ./target/debug/server)
  for _ in $(seq 1 60); do curl -sf "$BASE/api/health" >/dev/null 2>&1 && break; sleep 0.5; done
}

docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" todo-kit-rust:local cargo build --quiet --bin server --bin accounts

fail=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; fail=1; }
assert() { if [ "$2" = "$3" ]; then ok "$1 ($3)"; else ko "$1 : attendu $2, obtenu $3"; fi; }
verifier() { if eval "$2"; then ok "$1"; else ko "$1"; fi; }
code() { curl -s --max-time 30 -o /dev/null -w '%{http_code}' "$@"; }
statut() { sed -n '1s/^HTTP[^ ]* \([0-9]*\).*/\1/p' "$1"; }
lieu() { grep -i '^location:' "$1" | head -1 | sed -E 's/^[Ll]ocation: *//' | tr -d '\r'; }
champ() { printf '%s' "$2" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }

# Connexion déléguée complète pour $1 (alice|bob), mot de passe dans $T/$1.mdp. Le jar de cookies
# du fournisseur est propre à l'utilisateur. Laisse $T/$1.retour (en-têtes du retour chez nous),
# $T/$1.cookie et $T/$1.csrf (session locale), et l'URL de retour dans $T/$1.url.
connecter() {
  local u="$1" jar="$T/$1.jar" loc action
  curl -s -D "$T/$u.start" -o /dev/null "$BASE/api/auth/oidc/start"
  loc=$(lieu "$T/$u.start")
  curl -s -c "$jar" -b "$jar" -D "$T/$u.kc1" -o "$T/$u.html" "$loc"
  if [ "$(statut "$T/$u.kc1")" = 302 ]; then
    loc=$(lieu "$T/$u.kc1")        # session déjà ouverte chez le fournisseur : pas de formulaire
  else
    action=$(grep -o 'action="[^"]*login-actions/authenticate[^"]*"' "$T/$u.html" | head -1 | sed -e 's/^action="//' -e 's/"$//' -e 's/&amp;/\&/g')
    curl -s -c "$jar" -b "$jar" -D "$T/$u.kc2" -o /dev/null --data-urlencode "username=$u" \
      --data-urlencode "password@$T/$u.mdp" --data-urlencode "credentialId=" "$action"
    loc=$(lieu "$T/$u.kc2")
  fi
  printf '%s' "$loc" > "$T/$u.url"
  curl -s -D "$T/$u.retour" -o /dev/null "$loc"
  local poses; poses=$(grep -i '^set-cookie:' "$T/$u.retour" | tr -d '\r' || true)
  printf 'Cookie: %s\n' "$(printf '%s\n' "$poses" | sed -nE 's/^[Ss]et-[Cc]ookie: *([^;]*todo_(session|csrf)=[^;]+).*/\1/p' | paste -sd ';' - | sed 's/;/; /g')" > "$T/$u.cookie"
  printf 'X-CSRF-Token: %s\n' "$(printf '%s\n' "$poses" | sed -nE 's/^[Ss]et-[Cc]ookie: *todo_csrf=([^;]+).*/\1/p')" > "$T/$u.csrf"
}
printf '%s' "$MDP_ALICE" > "$T/alice.mdp"; printf '%s' "$MDP_BOB" > "$T/bob.mdp"

parcours() {
local HTTP="$1"
echo ""
echo "=== adaptateur HTTP : $HTTP"
demarrer_keycloak
demarrer_serveur "$HTTP"
rm -f "$T"/*.jar
verifier "adaptateur HTTP servi : $HTTP" "docker logs '$cid' 2>&1 | grep 'http $HTTP,' >/dev/null"

echo "— configuration : identité déléguée, routes par mot de passe fermées"
cfg=$(curl -s "$BASE/api/auth/config")
verifier "second facteur délégué au fournisseur (sonde de santé, ADR-009)" "curl -s '$BASE/api/health' | grep -q '\"secondFactor\":\"delegue\"'"
assert "POST /api/auth/second-factor/verify → 403 (délégué au fournisseur)" 403 "$(code -X POST "$BASE/api/auth/second-factor/verify" -H 'Content-Type: application/json' -d '{"code":"000000"}')"
verifier "GET /api/auth/config annonce oidc, sans inscription" "printf '%s' '$cfg' | grep -q '\"mode\":\"oidc\"' && printf '%s' '$cfg' | grep -q '\"registration\":false'"
printf '{"email":"%s","password":"%s"}' "$ALICE" "$(alea)" > "$T/creds.json"
assert "POST /api/auth/login → 403" 403 "$(code -X POST "$BASE/api/auth/login" -H 'Content-Type: application/json' --data-binary "@$T/creds.json")"
assert "POST /api/auth/register → 403" 403 "$(code -X POST "$BASE/api/auth/register" -H 'Content-Type: application/json' --data-binary "@$T/creds.json")"

echo "— un compte interne préexistant au même courriel (jamais rattaché par le courriel)"
alea > "$T/interne.mdp"
docker run --rm -i --network host -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" "${DB_ENV[@]}" \
  todo-kit-rust:local ./target/debug/accounts create "$ALICE" < "$T/interne.mdp" >/dev/null
interne=$(kit_sql "SELECT id FROM accounts WHERE email = '$ALICE' AND password_hash IS NOT NULL")
verifier "compte interne créé par la commande d'opérateur" "[ -n '$interne' ]"

echo "— connexion déléguée (alice) : fournisseur → retour → session locale"
connecter alice
assert "GET /api/auth/oidc/start → 303 vers le fournisseur" 303 "$(statut "$T/alice.start")"
depart=$(lieu "$T/alice.start")
verifier "redirection vers l'émetteur configuré" "[[ '$depart' == '$ISSUER/protocol/openid-connect/auth?'* ]]"
verifier "demande avec PKCE S256, état et nonce" \
  "[[ '$depart' == *code_challenge_method=S256* && '$depart' == *code_challenge=* && '$depart' == *state=* && '$depart' == *nonce=* ]]"
verifier "aucun vérificateur PKCE dans la redirection" "[[ '$depart' != *code_verifier* ]]"
verifier "le fournisseur renvoie vers notre retour avec un code" "[[ \"\$(cat '$T/alice.url')\" == '$BASE/api/auth/oidc/callback?'*code=* ]]"
assert "retour chez nous → 303" 303 "$(statut "$T/alice.retour")"
assert "… vers l'accueil" "/" "$(lieu "$T/alice.retour")"
verifier "cookie de session HttpOnly, SameSite=Strict" "grep -i '^set-cookie: *todo_session=' '$T/alice.retour' | grep -qi 'httponly' && grep -i '^set-cookie: *todo_session=' '$T/alice.retour' | grep -qi 'samesite=strict'"
me=$(curl -s -H "@$T/alice.cookie" "$BASE/api/auth/me")
assert "GET /api/auth/me → le courriel transmis par le fournisseur" "$ALICE" "$(champ email "$me")"
externe=$(champ id "$me")
verifier "compte délégué distinct du compte interne au même courriel" "[ -n '$externe' ] && [ '$externe' != '$interne' ]"
verifier "le compte délégué n'a pas de mot de passe" "[ \"\$(kit_sql \"SELECT COUNT(*) FROM accounts WHERE id = '$externe' AND password_hash IS NULL AND external_issuer = '$ISSUER'\")\" = 1 ]"
cree=$(curl -s -w '\n%{http_code}' -H "@$T/alice.cookie" -H "@$T/alice.csrf" -X POST "$BASE/api/todos" -H 'Content-Type: application/json' -d '{"title":"via le fournisseur"}')
assert "POST /api/todos avec la session déléguée → 201" 201 "$(printf '%s' "$cree" | tail -n1)"
assert "même session, sans en-tête anti-falsification → 403" 403 "$(code -H "@$T/alice.cookie" -X POST "$BASE/api/todos" -H 'Content-Type: application/json' -d '{"title":"x"}')"

echo "— refus au retour"
curl -s -D "$T/rejoue" -o /dev/null "$(cat "$T/alice.url")"
assert "retour rejoué (état à usage unique) → accueil, connexion refusée" "/#connexion-refusee" "$(lieu "$T/rejoue")"
verifier "… sans cookie de session" "! grep -qi '^set-cookie: *todo_session=[^;]' '$T/rejoue'"
curl -s -D "$T/forge" -o /dev/null "$BASE/api/auth/oidc/callback?code=$(alea 8)&state=$(alea 16)"
assert "état forgé → connexion refusée" "/#connexion-refusee" "$(lieu "$T/forge")"
curl -s -D "$T/vide" -o /dev/null "$BASE/api/auth/oidc/callback"
assert "retour sans code ni état → connexion refusée" "/#connexion-refusee" "$(lieu "$T/vide")"
connecter bob
assert "courriel non vérifié par le fournisseur (bob) → connexion refusée" "/#connexion-refusee" "$(lieu "$T/bob.retour")"
verifier "… et aucun compte créé pour bob" "[ \"\$(kit_sql \"SELECT COUNT(*) FROM accounts WHERE email = '$BOB'\")\" = 0 ]"

echo "— seconde connexion : même compte"
connecter alice
second=$(champ id "$(curl -s -H "@$T/alice.cookie" "$BASE/api/auth/me")")
assert "même compte délégué à la seconde connexion" "$externe" "$second"
verifier "le todo créé à la première connexion est là" "curl -s -H '@$T/alice.cookie' '$BASE/api/todos' | grep -q 'via le fournisseur'"

echo "— déconnexion"
fin=$(curl -s -H "@$T/alice.cookie" -H "@$T/alice.csrf" -X POST "$BASE/api/auth/logout")
verifier "POST /api/auth/logout → adresse de fin de session chez le fournisseur" "[[ \"\$(champ endSessionUrl '$fin')\" == '$ISSUER/protocol/openid-connect/logout?'*client_id=todo-kit* ]]"
assert "après déconnexion, la session est refusée → 401" 401 "$(code -H "@$T/alice.cookie" "$BASE/api/auth/me")"

echo "— fournisseur injoignable"
curl -s -D "$T/start-panne" -o /dev/null "$BASE/api/auth/oidc/start"
etat=$(lieu "$T/start-panne" | sed -nE 's/.*[?&]state=([^&]*).*/\1/p')
docker stop "$kc" >/dev/null; kc=""
curl -s -D "$T/panne" -o /dev/null "$BASE/api/auth/oidc/callback?code=$(alea 8)&state=$etat"
assert "échange du code impossible → accueil, connexion indisponible" "/#connexion-indisponible" "$(lieu "$T/panne")"

echo "— aucun secret en clair, en base ou dans le journal"
docker logs "$cid" > "$T/journal" 2>&1
{ kit_sql "SELECT accounts::text FROM accounts"; kit_sql "SELECT auth_tokens::text FROM auth_tokens"; kit_sql "SELECT oidc_requests::text FROM oidc_requests"; } > "$T/base"
{ printf '%s\n%s\n%s\n' "$SECRET_CLIENT" "$MDP_ALICE" "$MDP_BOB"; sed -nE 's/.*todo_session=([^;]*).*/\1/p' "$T/alice.cookie"; } > "$T/secrets"
verifier "ni secret du client, ni mot de passe, ni session dans la base" "! grep -qFf '$T/secrets' '$T/base'"
verifier "ni secret du client, ni mot de passe, ni session dans le journal" "[ -s '$T/journal' ] && ! grep -qFf '$T/secrets' '$T/journal'"
docker stop "$cid" >/dev/null 2>&1; cid=""
}

parcours actix
parcours axum

echo ""
if [ "$fail" = 0 ]; then echo "e2e-oidc (identité déléguée, Keycloak, actix et axum): 🟢"; else echo "e2e-oidc: 🔴"; fi
exit "$fail"
