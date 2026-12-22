#!/usr/bin/env bash
# Gate `oidc` (ADR-005 du kit) — identité DÉLÉGUÉE (TODO_IDENTITE=oidc) prouvée contre un vrai
# fournisseur OpenID Connect : Keycloak (image publique épinglée, celle de kit-actix et kit-fastapi)
# en mode dev, sur 127.0.0.1, avec la MÊME liste d'assertions sur les deux adaptateurs HTTP :
# apiplatform (sessions Symfony) puis vanilla (session gardée en base, SEC-K51), chacun aussi dans
# un vrai navigateur.
#
# Le royaume, le secret du client et les mots de passe sont TIRÉS à chaque exécution et écrits
# dans un répertoire temporaire : rien de tout cela n'est versionné ni passé en argument.
# Parcours : redirection vers le fournisseur (code + PKCE S256), formulaire du fournisseur, retour,
# session locale (le même cookie que l'identité interne), puis les refus : retour rejoué, état
# forgé, courriel non vérifié, routes par mot de passe et du second facteur fermées, jamais de
# rattachement par courriel à un compte interne, et le fournisseur injoignable (conteneur
# suspendu) : au retour, puis au départ (PHP ne garde rien entre deux requêtes).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_php_image; ensure_vendor; ensure_mysql; ensure_visual_image; ensure_visual_modules
T="$(mktemp -d)"; chmod 755 "$T"   # lisible par l'utilisateur de l'image Keycloak (royaume monté)
BASE=http://127.0.0.1:8080
KC="http://127.0.0.1:$KEYCLOAK_PORT"
ISSUER="$KC/realms/kit"
# Journaux de chaque service lancé : kit_serve efface var/log et le conteneur, on les relève avant.
releve() { docker logs todo-web >> "$T/journal" 2>&1 || true; cat "$ROOT"/var/log/*.log >> "$T/journal" 2>/dev/null || true; }
nettoyer() {
  kit_stop
  docker unpause "$KEYCLOAK_CONTENEUR" >/dev/null 2>&1 || true
  docker rm -f "$KEYCLOAK_CONTENEUR" >/dev/null 2>&1 || true
  rm -rf "$T"; return 0
}
trap nettoyer EXIT
docker rm -f "$KEYCLOAK_CONTENEUR" >/dev/null 2>&1 || true
for _ in $(seq 1 60); do docker ps -aq --filter name="^$KEYCLOAK_CONTENEUR\$" | grep -q . || break; sleep 0.5; done
alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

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
# Secret du client par fichier, jamais en argument de commande.
( umask 077; printf 'OIDC_CLIENT_SECRET=%s\n' "$SECRET_CLIENT" > "$T/oidc.env" )
OIDC=(--env-file "$T/oidc.env" -e TODO_IDENTITE=oidc -e OIDC_ISSUER="$ISSUER" -e OIDC_CLIENT_ID=todo-kit
  -e OIDC_REDIRECT_URI="$BASE/api/auth/oidc/callback")

echo "[kit] Keycloak (mode dev) sur $KC…" >&2
docker run -d --rm --name "$KEYCLOAK_CONTENEUR" --network host -v "$T/royaume":/opt/keycloak/data/import:ro "$KEYCLOAK_IMAGE" \
  start-dev --import-realm --http-host=127.0.0.1 --http-port="$KEYCLOAK_PORT" >/dev/null
for _ in $(seq 1 180); do curl -sf "$ISSUER/.well-known/openid-configuration" >/dev/null 2>&1 && break; sleep 1; done
curl -sf "$ISSUER/.well-known/openid-configuration" >/dev/null || { echo "[kit] Keycloak n'a pas démarré à temps" >&2; exit 1; }

fail=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; fail=1; }
assert() { if [ "$2" = "$3" ]; then ok "$1 ($3)"; else ko "$1 : attendu $2, obtenu $3"; fi; }
verifier() { if eval "$2"; then ok "$1"; else ko "$1"; fi; }
code() { curl -s --max-time 40 -o /dev/null -w '%{http_code}' "$@"; }
statut() { sed -n '1s/^HTTP[^ ]* \([0-9]*\).*/\1/p' "$1"; }
lieu() { grep -i '^location:' "$1" | head -1 | sed -E 's/^[Ll]ocation: *//' | tr -d '\r'; }
champ() { printf '%s' "$2" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }
sql() { docker exec todo-mysql mysql -uroot -proot -N -B -e "$1" todo 2>/dev/null; }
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
  printf 'Cookie: %s\n' "$(printf '%s\n' "$poses" | sed -nE 's/^[Ss]et-[Cc]ookie: *(kit_session=[^;]+).*/\1/p' | tail -1)" > "$T/$u.cookie"
}
printf '%s' "$MDP_ALICE" > "$T/alice.mdp"; printf '%s' "$MDP_BOB" > "$T/bob.mdp"

# Le parcours complet sur un adaptateur ($1 : apiplatform | vanilla) ; $2 : la ligne que son journal
# porte pour un retour du fournisseur (preuve que le journal relevé couvre le service délégué).
parcours() {
local HTTP="$1" PREUVE_JOURNAL="$2"
: > "$T/journal"
echo ""; echo "[$HTTP]"
kit_reset_db >/dev/null
kit_serve "$HTTP" cqrs "${OIDC[@]}"

echo "— configuration : identité déléguée, routes par mot de passe et du second facteur fermées"
cfg=$(curl -s "$BASE/api/auth/config")
verifier "GET /api/auth/config annonce oidc, sans inscription" "printf '%s' '$cfg' | grep -q '\"mode\":\"oidc\"' && printf '%s' '$cfg' | grep -q '\"registration\":false'"
verifier "GET /api/health : second facteur délégué, inscription fermée" "curl -s '$BASE/api/health' | grep -q '\"secondFactor\":\"delegue\"' && curl -s '$BASE/api/health' | grep -q '\"registration\":\"closed\"'"
printf '{"email":"%s","password":"%s"}' "$ALICE" "$(alea)" > "$T/creds.json"
assert "SEC-K50 POST /api/login → 403" 403 "$(code -X POST "$BASE/api/login" "${ORIGINE[@]}" -H 'Content-Type: application/json' --data-binary "@$T/creds.json")"
assert "SEC-K50 POST /api/register → 403" 403 "$(code -X POST "$BASE/api/register" "${ORIGINE[@]}" -H 'Content-Type: application/json' --data-binary "@$T/creds.json")"
assert "SEC-K50 POST /api/auth/second-factor/verify → 403" 403 "$(code -X POST "$BASE/api/auth/second-factor/verify" "${ORIGINE[@]}" -H 'Content-Type: application/json' -d '{"code":"123456"}')"
assert "SEC-K50 POST /api/auth/second-factor/enrolment → 403" 403 "$(code -X POST "$BASE/api/auth/second-factor/enrolment" "${ORIGINE[@]}")"
assert "SEC-K50 POST /api/auth/second-factor/enrolment/confirm → 403" 403 "$(code -X POST "$BASE/api/auth/second-factor/enrolment/confirm" "${ORIGINE[@]}" -H 'Content-Type: application/json' -d '{"code":"123456"}')"

echo "— un compte interne préexistant au même courriel (jamais rattaché par le courriel)"
alea | kit_php php bin/account.php create "$ALICE" >/dev/null
interne=$(sql "SELECT id FROM accounts WHERE email = '$ALICE' AND password_hash IS NOT NULL")
verifier "compte interne créé par la commande d'opérateur" "[ -n '$interne' ]"

echo "— la demande en attente : l'état n'est gardé qu'en empreinte"
curl -s -D "$T/attente" -o /dev/null "$BASE/api/auth/oidc/start"
ETAT=$(lieu "$T/attente" | sed -nE 's/.*[?&]state=([^&]*).*/\1/p')
assert "SEC-K50 l'empreinte de l'état est en base" 1 "$(sql "SELECT COUNT(*) FROM oidc_requests WHERE state_digest = SHA2('$ETAT', 256)")"
assert "SEC-K50 l'état lui-même n'y est pas" 0 "$(sql "SELECT COUNT(*) FROM oidc_requests WHERE state_digest = '$ETAT' OR code_verifier = '$ETAT' OR nonce = '$ETAT'")"

echo "— connexion déléguée (alice) : fournisseur → retour → session locale"
connecter alice
assert "GET /api/auth/oidc/start → 303 vers le fournisseur" 303 "$(statut "$T/alice.start")"
depart=$(lieu "$T/alice.start")
verifier "redirection vers l'émetteur configuré" "[[ '$depart' == '$ISSUER/protocol/openid-connect/auth?'* ]]"
verifier "SEC-K50 demande avec PKCE S256, état et nonce" \
  "[[ '$depart' == *code_challenge_method=S256* && '$depart' == *code_challenge=* && '$depart' == *state=* && '$depart' == *nonce=* ]]"
verifier "aucun vérificateur PKCE dans la redirection" "[[ '$depart' != *code_verifier* ]]"
verifier "le fournisseur renvoie vers notre retour avec un code" "[[ \"\$(cat '$T/alice.url')\" == '$BASE/api/auth/oidc/callback?'*code=* ]]"
assert "retour chez nous → 303" 303 "$(statut "$T/alice.retour")"
assert "… vers l'accueil" "/" "$(lieu "$T/alice.retour")"
verifier "cookie de session HttpOnly, SameSite=Strict" "grep -i '^set-cookie: *kit_session=' '$T/alice.retour' | tail -1 | grep -qi 'httponly' && grep -i '^set-cookie: *kit_session=' '$T/alice.retour' | tail -1 | grep -qi 'samesite=strict'"
me=$(curl -s -H "@$T/alice.cookie" "$BASE/api/me")
assert "GET /api/me → le courriel transmis par le fournisseur" "$ALICE" "$(champ email "$me")"
externe=$(champ id "$me")
verifier "SEC-K50 compte délégué distinct du compte interne au même courriel" "[ -n '$externe' ] && [ '$externe' != '$interne' ]"
verifier "SEC-K50 le compte délégué n'a ni mot de passe ni index" "[ \"\$(sql \"SELECT COUNT(*) FROM accounts WHERE id = '$externe' AND password_hash IS NULL AND email_index IS NULL AND external_issuer = '$ISSUER'\")\" = 1 ]"
ETAT_A=$(printf '%s' "$depart" | sed -nE 's/.*[?&]state=([^&]*).*/\1/p')
assert "SEC-K50 la demande d'alice est consommée (usage unique)" 0 "$(sql "SELECT COUNT(*) FROM oidc_requests WHERE state_digest = SHA2('$ETAT_A', 256)")"
cree=$(curl -s -w '\n%{http_code}' -H "@$T/alice.cookie" "${ORIGINE[@]}" -X POST "$BASE/api/todos" -H 'Content-Type: application/json' -d '{"title":"via le fournisseur"}')
assert "POST /api/todos avec la session déléguée → 201" 201 "$(printf '%s' "$cree" | tail -n1)"
assert "même session, origine étrangère → 403" 403 "$(code -H "@$T/alice.cookie" -H 'Origin: https://ailleurs.exemple.test' -X POST "$BASE/api/todos" -H 'Content-Type: application/json' -d '{"title":"x"}')"
assert "SEC-K50 la session déléguée n'ouvre pas l'enrôlement d'un second facteur → 403" 403 "$(code -H "@$T/alice.cookie" "${ORIGINE[@]}" -X POST "$BASE/api/auth/second-factor/enrolment")"
assert "la session déléguée émet un jeton porteur (session récente) → 201" 201 "$(code -H "@$T/alice.cookie" "${ORIGINE[@]}" -X POST "$BASE/api/tokens")"
assert "la session seule ne révoque pas de jeton porteur (aucun jeton) → 400" 400 "$(code -H "@$T/alice.cookie" "${ORIGINE[@]}" -X DELETE "$BASE/api/tokens/current")"
assert "déconnexion sans session → 401" 401 "$(code "${ORIGINE[@]}" -X POST "$BASE/api/logout")"

echo "— refus au retour"
curl -s -D "$T/rejoue" -o /dev/null "$(cat "$T/alice.url")"
assert "SEC-K50 retour rejoué (état à usage unique) → connexion refusée" "/#connexion-refusee" "$(lieu "$T/rejoue")"
verifier "… sans cookie de session" "! grep -qi '^set-cookie: *kit_session=[^;]' '$T/rejoue'"
curl -s -D "$T/forge" -o /dev/null "$BASE/api/auth/oidc/callback?code=$(alea 8)&state=$(alea 16)"
assert "SEC-K50 état forgé → connexion refusée" "/#connexion-refusee" "$(lieu "$T/forge")"
curl -s -D "$T/vide" -o /dev/null "$BASE/api/auth/oidc/callback"
assert "retour sans code ni état → connexion refusée" "/#connexion-refusee" "$(lieu "$T/vide")"
curl -s -D "$T/refus-kc" -o /dev/null "$BASE/api/auth/oidc/callback?error=access_denied&state=$(alea 16)"
assert "refus du fournisseur (error=access_denied) → connexion refusée" "/#connexion-refusee" "$(lieu "$T/refus-kc")"
connecter bob
assert "SEC-K50 courriel non vérifié par le fournisseur (bob) → connexion refusée" "/#connexion-refusee" "$(lieu "$T/bob.retour")"
verifier "… et aucun compte créé pour bob" "[ \"\$(sql \"SELECT COUNT(*) FROM accounts WHERE email = '$BOB'\")\" = 0 ]"

echo "— seconde connexion : même compte"
connecter alice
second=$(champ id "$(curl -s -H "@$T/alice.cookie" "$BASE/api/me")")
assert "SEC-K50 même compte délégué à la seconde connexion" "$externe" "$second"
verifier "le todo créé à la première connexion est là" "curl -s -H '@$T/alice.cookie' '$BASE/api/todos' | grep -q 'via le fournisseur'"

echo "— déconnexion"
fin=$(curl -s -H "@$T/alice.cookie" "${ORIGINE[@]}" -X POST "$BASE/api/logout")
verifier "POST /api/logout → adresse de fin de session chez le fournisseur" "[[ \"\$(champ endSessionUrl '$fin' | sed 's#\\\\/#/#g')\" == '$ISSUER/protocol/openid-connect/logout?'*client_id=todo-kit* ]]"
assert "après déconnexion, la session est refusée → 401" 401 "$(code -H "@$T/alice.cookie" "$BASE/api/me")"

echo "— l'écran de connexion déléguée, dans un vrai navigateur (îlot, client généré)"
mkdir -p "$ROOT/harness/rapports/oidc/$HTTP"
( umask 077; printf 'OIDC_PASSWORD=%s\n' "$MDP_ALICE" > "$T/navigateur.env" )   # jamais en argument
if docker run --rm --network host -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$ROOT":/app -w /app/harness/visual \
    -e OIDC_BASE_URL="$BASE" -e OIDC_ISSUER="$ISSUER" -e OIDC_USER=alice -e OIDC_EMAIL="$ALICE" \
    --env-file "$T/navigateur.env" -e OIDC_CAPTURES="/app/harness/rapports/oidc/$HTTP" \
    todo-kit-visual:local node oidc.mjs > "$T/navigateur" 2>&1; then
  cat "$T/navigateur"
else
  cat "$T/navigateur"; ko "parcours de l'écran délégué dans le navigateur"
fi

echo "— fournisseur injoignable (conteneur suspendu)"
curl -s -D "$T/start-panne" -o /dev/null "$BASE/api/auth/oidc/start"
etat=$(lieu "$T/start-panne" | sed -nE 's/.*[?&]state=([^&]*).*/\1/p')
docker pause "$KEYCLOAK_CONTENEUR" >/dev/null
curl -s --max-time 40 -D "$T/panne" -o /dev/null "$BASE/api/auth/oidc/callback?code=$(alea 8)&state=$etat"
assert "échange du code impossible → accueil, connexion indisponible" "/#connexion-indisponible" "$(lieu "$T/panne")"
verifier "… sans cookie de session" "! grep -qi '^set-cookie: *kit_session=[^;]' '$T/panne'"
assert "départ avec le fournisseur injoignable → 503" 503 "$(code "$BASE/api/auth/oidc/start")"
docker unpause "$KEYCLOAK_CONTENEUR" >/dev/null
assert "fournisseur revenu → le départ redirige de nouveau (303)" 303 "$(code "$BASE/api/auth/oidc/start")"

echo "— identité interne : les routes déléguées n'existent pas"
releve; kit_serve "$HTTP" cqrs
assert "GET /api/auth/oidc/start en identité interne → 404" 404 "$(code "$BASE/api/auth/oidc/start")"
assert "GET /api/auth/oidc/callback en identité interne → 404" 404 "$(code "$BASE/api/auth/oidc/callback?code=x&state=y")"
verifier "GET /api/auth/config annonce interne" "curl -s '$BASE/api/auth/config' | grep -q '\"mode\":\"interne\"'"

echo "— aucun secret en clair, en base ou dans le journal"
releve
{ sql "SELECT * FROM accounts"; sql "SELECT * FROM access_tokens"; sql "SELECT * FROM oidc_requests"; sql "SELECT * FROM web_sessions"; } > "$T/base"
{ printf '%s\n%s\n%s\n' "$SECRET_CLIENT" "$MDP_ALICE" "$MDP_BOB"; sed -nE 's/.*kit_session=([^;]*).*/\1/p' "$T/alice.cookie"; } | grep -v '^$' > "$T/secrets"
verifier "ni secret du client, ni mot de passe, ni session dans la base" "! grep -qFf '$T/secrets' '$T/base'"
# Le serveur intégré de PHP n'écrit pas la ligne de requête quand un routeur est posé : la preuve que
# le journal couvre le service délégué est la route relevée par le noyau (apiplatform,
# KIT_LOG_LEVEL=debug) ou l'issue du retour écrite par l'adaptateur (vanilla).
verifier "le journal relevé couvre le service délégué (retour du fournisseur)" "grep -qF '$PREUVE_JOURNAL' '$T/journal'"
verifier "ni secret du client, ni mot de passe, ni session dans le journal" "[ -s '$T/journal' ] && ! grep -qFf '$T/secrets' '$T/journal'"
}

parcours apiplatform 'kit_oidc_callback'
releve; kit_stop
parcours vanilla 'connexion déléguée acceptée'

echo ""
if [ "$fail" = 0 ]; then echo "e2e-oidc (identité déléguée, Keycloak, apiplatform et vanilla): 🟢"; else echo "e2e-oidc: 🔴"; fi
exit "$fail"
