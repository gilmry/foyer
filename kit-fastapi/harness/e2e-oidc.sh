#!/usr/bin/env bash
# Gate `oidc` (ADR-006) — identité DÉLÉGUÉE (TODO_IDENTITE=oidc) prouvée contre un vrai fournisseur
# OpenID Connect : Keycloak (image publique figée, la même que kit-actix) en mode dev, sur
# 127.0.0.1, sans navigateur, sur les DEUX adaptateurs HTTP (FastAPI, puis Starlette).
#
# Le royaume, le secret du client et les mots de passe sont TIRÉS à chaque exécution et écrits
# dans un répertoire temporaire : rien de tout cela n'est versionné.
# Parcours : redirection vers le fournisseur (code + PKCE S256), formulaire du fournisseur, retour,
# session locale (le même cookie que le mode interne), puis les refus : retour rejoué, état forgé,
# courriel non vérifié, routes par mot de passe et du second facteur fermées, jamais de
# rattachement par courriel à un compte interne, et le fournisseur injoignable (conteneur
# suspendu) : au retour, puis au départ d'un processus neuf.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image; ensure_postgres; ensure_visual_image; ensure_visual_modules
T="$(mktemp -d)"; chmod 755 "$T"   # lisible par l'utilisateur de l'image Keycloak (royaume monté)
PORT="${KIT_OIDC_PORT:-18086}"
NOM_KC=todo-keycloak-fastapi; NOM_APP=todo-oidc-fastapi
cid=""
arreter_app() {
  if [ -n "$cid" ]; then docker logs "$cid" >> "$T/journal" 2>&1 || true; docker stop "$cid" >/dev/null 2>&1 || true; fi
  cid=""
  for _ in $(seq 1 40); do docker ps -a --format '{{.Names}}' | grep -qx "$NOM_APP" || break; sleep 0.5; done
}
nettoyer() {
  arreter_app
  docker unpause "$NOM_KC" >/dev/null 2>&1 || true
  docker rm -f "$NOM_KC" >/dev/null 2>&1 || true
  rm -rf "$T"; return 0
}
trap nettoyer EXIT
docker rm -f "$NOM_KC" "$NOM_APP" >/dev/null 2>&1 || true
alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

BASE="http://127.0.0.1:$PORT"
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
# Secrets de l'application par fichier, jamais en argument de commande.
printf 'OIDC_CLIENT_SECRET=%s\nTODO_SECRET_KEY=%s\n' "$SECRET_CLIENT" "$(alea 32)" > "$T/oidc.env"

echo "[kit] Keycloak (mode dev) sur $KC…" >&2
docker run -d --rm --name "$NOM_KC" --network host -v "$T/royaume":/opt/keycloak/data/import:ro "$KEYCLOAK_IMAGE" \
  start-dev --import-realm --http-host=127.0.0.1 --http-port="$KEYCLOAK_PORT" >/dev/null
for _ in $(seq 1 180); do curl -sf "$ISSUER/.well-known/openid-configuration" >/dev/null 2>&1 && break; sleep 1; done
curl -sf "$ISSUER/.well-known/openid-configuration" >/dev/null || { echo "[kit] Keycloak n'a pas démarré à temps" >&2; exit 1; }

# L'application, identité déléguée, sans TODO_MFA_KEY (le second facteur est celui du fournisseur).
demarrer_app() {
  arreter_app
  cid=$(docker run -d --rm --name "$NOM_APP" --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app \
    "${DB_ENV[@]}" --env-file "$T/oidc.env" -e TODO_ENV=development -e TODO_PUBLIC_URL="$BASE" \
    -e TODO_HTTP="$1" -e TODO_IDENTITE=oidc -e OIDC_ISSUER="$ISSUER" -e OIDC_CLIENT_ID=todo-kit \
    -e OIDC_REDIRECT_URI="$BASE/api/auth/oidc/callback" \
    todo-kit-fastapi:local uvicorn app.http.app:app --host 127.0.0.1 --port "$PORT" --log-level info)
  for _ in $(seq 1 60); do curl -sf "$BASE/api/health" >/dev/null 2>&1 && return 0; sleep 0.5; done
  echo "  ✗ serveur injoignable"; docker logs "$cid" 2>&1 | tail -10; return 1
}

fail=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; fail=1; }
assert() { if [ "$2" = "$3" ]; then ok "$1 ($3)"; else ko "$1 : attendu $2, obtenu $3"; fi; }
verifier() { if eval "$2"; then ok "$1"; else ko "$1"; fi; }
code() { curl -s --max-time 30 -o /dev/null -w '%{http_code}' "$@"; }
statut() { sed -n '1s/^HTTP[^ ]* \([0-9]*\).*/\1/p' "$1"; }
lieu() { grep -i '^location:' "$1" | head -1 | sed -E 's/^[Ll]ocation: *//' | tr -d '\r'; }
champ() { printf '%s' "$2" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }
ORIGINE=(-H "Origin: $BASE")

# Connexion déléguée complète pour $1 (alice|bob), mot de passe dans $T/$1.mdp. Le jar de cookies
# du fournisseur est propre à l'utilisateur. Laisse $T/$1.retour (en-têtes du retour chez nous),
# $T/$1.cookie (session locale) et l'URL de retour dans $T/$1.url.
connecter() {
  local u="$1" jar="$T/$1.jar" loc action
  curl -s --max-time 30 -D "$T/$u.start" -o /dev/null "$BASE/api/auth/oidc/start"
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
  curl -s --max-time 30 -D "$T/$u.retour" -o /dev/null "$loc"
  local poses; poses=$(grep -i '^set-cookie:' "$T/$u.retour" | tr -d '\r' || true)
  printf 'Cookie: %s\n' "$(printf '%s\n' "$poses" | sed -nE 's/^[Ss]et-[Cc]ookie: *([^;]*todo_session=[^;]+).*/\1/p' | head -1)" > "$T/$u.cookie"
}
printf '%s' "$MDP_ALICE" > "$T/alice.mdp"; printf '%s' "$MDP_BOB" > "$T/bob.mdp"

parcours() {
  local http="$1"
  echo ""; echo "[$http]"
  reset_schema
  kit_py python -m app.migrate up >/dev/null
  rm -f "$T"/*.jar
  demarrer_app "$http" || { fail=1; return 0; }

  echo "— configuration : identité déléguée, routes par mot de passe et du second facteur fermées"
  cfg=$(curl -s "$BASE/api/auth/config")
  verifier "GET /api/auth/config annonce oidc, sans inscription" "printf '%s' '$cfg' | grep -q '\"mode\":\"oidc\"' && printf '%s' '$cfg' | grep -q '\"registration\":false'"
  verifier "GET /api/health : second facteur délégué" "curl -s '$BASE/api/health' | grep -q '\"secondFactor\":\"delegue\"'"
  printf '{"email":"%s","password":"%s"}' "$ALICE" "$(alea)" > "$T/creds.json"
  assert "POST /api/auth/login → 403" 403 "$(code -X POST "$BASE/api/auth/login" "${ORIGINE[@]}" -H 'Content-Type: application/json' --data-binary "@$T/creds.json")"
  assert "POST /api/auth/register → 403" 403 "$(code -X POST "$BASE/api/auth/register" "${ORIGINE[@]}" -H 'Content-Type: application/json' --data-binary "@$T/creds.json")"
  assert "POST /api/auth/second-factor/verify → 403" 403 "$(code -X POST "$BASE/api/auth/second-factor/verify" "${ORIGINE[@]}" -H 'Content-Type: application/json' -d '{"code":"123456"}')"
  assert "POST /api/auth/second-factor/enrolment → 403" 403 "$(code -X POST "$BASE/api/auth/second-factor/enrolment" "${ORIGINE[@]}")"

  echo "— un compte interne préexistant au même courriel (jamais rattaché par le courriel)"
  alea > "$T/interne.mdp"
  kit_py python -m app.accounts create "$ALICE" < "$T/interne.mdp" >/dev/null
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
  verifier "cookie de session HttpOnly, SameSite=Strict" "grep -i '^set-cookie: *[^=]*todo_session=' '$T/alice.retour' | grep -qi 'httponly' && grep -i '^set-cookie: *[^=]*todo_session=' '$T/alice.retour' | grep -qi 'samesite=strict'"
  me=$(curl -s -H "@$T/alice.cookie" "$BASE/api/auth/me")
  assert "GET /api/auth/me → le courriel transmis par le fournisseur" "$ALICE" "$(champ email "$me")"
  externe=$(champ id "$me")
  verifier "compte délégué distinct du compte interne au même courriel" "[ -n '$externe' ] && [ '$externe' != '$interne' ]"
  verifier "le compte délégué n'a ni mot de passe ni index" "[ \"\$(kit_sql \"SELECT COUNT(*) FROM accounts WHERE id = '$externe' AND password_hash IS NULL AND email_index IS NULL AND external_issuer = '$ISSUER'\")\" = 1 ]"
  cree=$(curl -s -w '\n%{http_code}' -H "@$T/alice.cookie" "${ORIGINE[@]}" -X POST "$BASE/api/todos" -H 'Content-Type: application/json' -d '{"title":"via le fournisseur"}')
  assert "POST /api/todos avec la session déléguée → 201" 201 "$(printf '%s' "$cree" | tail -n1)"
  assert "même session, origine étrangère → 403" 403 "$(code -H "@$T/alice.cookie" -H 'Origin: https://ailleurs.exemple.test' -X POST "$BASE/api/todos" -H 'Content-Type: application/json' -d '{"title":"x"}')"
  assert "la session déléguée n'ouvre pas l'enrôlement d'un second facteur → 403" 403 "$(code -H "@$T/alice.cookie" "${ORIGINE[@]}" -X POST "$BASE/api/auth/second-factor/enrolment")"

  echo "— refus au retour"
  curl -s -D "$T/rejoue" -o /dev/null "$(cat "$T/alice.url")"
  assert "retour rejoué (état à usage unique) → accueil, connexion refusée" "/#connexion-refusee" "$(lieu "$T/rejoue")"
  verifier "… sans cookie de session" "! grep -qi '^set-cookie: *[^=]*todo_session=[^;]' '$T/rejoue'"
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
  fin=$(curl -s -H "@$T/alice.cookie" "${ORIGINE[@]}" -X POST "$BASE/api/auth/logout")
  verifier "POST /api/auth/logout → adresse de fin de session chez le fournisseur" "[[ \"\$(champ endSessionUrl '$fin')\" == '$ISSUER/protocol/openid-connect/logout?'*client_id=todo-kit* ]]"
  assert "après déconnexion, la session est refusée → 401" 401 "$(code -H "@$T/alice.cookie" "$BASE/api/auth/me")"

  echo "— l'écran de connexion déléguée, dans un vrai navigateur (îlot, client généré)"
  mkdir -p "$ROOT/harness/rapports/oidc"
  (umask 077; printf 'OIDC_PASSWORD=%s\n' "$MDP_ALICE" > "$T/navigateur.env")  # jamais en argument
  if docker run --rm --network host -v "$ROOT":/app -w /app/harness/visual \
      -e OIDC_BASE_URL="$BASE" -e OIDC_ISSUER="$ISSUER" -e OIDC_USER=alice -e OIDC_EMAIL="$ALICE" \
      --env-file "$T/navigateur.env" -e OIDC_CAPTURES="/app/harness/rapports/oidc/$http" \
      todo-kit-visual:local node oidc.mjs > "$T/navigateur" 2>&1; then
    cat "$T/navigateur"
  else
    cat "$T/navigateur"; echo "  ✗ parcours de l'écran délégué dans le navigateur"; fail=1
  fi

  echo "— fournisseur injoignable (conteneur suspendu)"
  curl -s -D "$T/start-panne" -o /dev/null "$BASE/api/auth/oidc/start"
  etat=$(lieu "$T/start-panne" | sed -nE 's/.*[?&]state=([^&]*).*/\1/p')
  docker pause "$NOM_KC" >/dev/null
  curl -s --max-time 40 -D "$T/panne" -o /dev/null "$BASE/api/auth/oidc/callback?code=$(alea 8)&state=$etat"
  assert "échange du code impossible → accueil, connexion indisponible" "/#connexion-indisponible" "$(lieu "$T/panne")"
  verifier "… sans cookie de session" "! grep -qi '^set-cookie: *[^=]*todo_session=[^;]' '$T/panne'"
  # Processus neuf : la découverte n'est pas en mémoire, le départ lui-même échoue.
  demarrer_app "$http" || fail=1
  assert "départ avec le fournisseur injoignable → 503" 503 "$(code --max-time 40 "$BASE/api/auth/oidc/start")"
  docker unpause "$NOM_KC" >/dev/null
  assert "fournisseur revenu → le départ redirige de nouveau (303)" 303 "$(code --max-time 40 "$BASE/api/auth/oidc/start")"

  echo "— aucun secret en clair, en base ou dans le journal"
  arreter_app
  { kit_sql "SELECT accounts::text FROM accounts"; kit_sql "SELECT auth_tokens::text FROM auth_tokens"; kit_sql "SELECT oidc_requests::text FROM oidc_requests"; } > "$T/base"
  { printf '%s\n%s\n%s\n' "$SECRET_CLIENT" "$MDP_ALICE" "$MDP_BOB"; sed -nE 's/.*todo_session=([^;]*).*/\1/p' "$T/alice.cookie"; } > "$T/secrets"
  verifier "ni secret du client, ni mot de passe, ni session dans la base" "! grep -qFf '$T/secrets' '$T/base'"
  verifier "ni secret du client, ni mot de passe, ni session dans le journal" "[ -s '$T/journal' ] && ! grep -qFf '$T/secrets' '$T/journal'"
  rm -f "$T/journal"
}

parcours fastapi
parcours starlette

echo ""
if [ "$fail" = 0 ]; then echo "e2e-oidc (identité déléguée, Keycloak, FastAPI et Starlette): 🟢"; else echo "e2e-oidc: 🔴"; fi
exit "$fail"
