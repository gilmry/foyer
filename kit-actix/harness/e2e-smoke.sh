#!/usr/bin/env bash
# Gate `e2e` (smoke HTTP) — parcours de référence, identité et cloisonnement, sans navigateur.
#
# Sans variable : serveur actix réel + PostgreSQL du harnais (base vide, migrations jouées par le
#   serveur à son démarrage), login sans privilège, mode production (cookies Secure, `__Host-`).
#   TODO_HTTP=actix|axum choisit l'adaptateur HTTP (défaut actix).
#   TODO_PERSISTENCE=cqrs|orm choisit l'adaptateur. Les deux comptes sont créés par la route
#   d'inscription (ouverte pour l'occasion), avec des mots de passe tirés à chaque exécution.
# Avec E2E_BASE_URL=https://… : le même parcours contre une adresse déjà en service (un déploiement
#   réel, ou la répétition locale). Ni Docker, ni remise à zéro : le smoke supprime ce qu'il crée
#   et révoque ses sessions et jetons. Les deux comptes existent déjà (`accounts create …`) :
#     E2E_EMAIL_A, E2E_PASSWORD_A, E2E_EMAIL_B, E2E_PASSWORD_B
#   L'inscription y est attendue FERMÉE (E2E_REGISTRATION=open si le déploiement la laisse ouverte).
#   Second facteur (ADR-009, exigé par défaut) : un compte déjà enrôlé donne sa clé TOTP en base 32
#   par E2E_TOTP_A et E2E_TOTP_B ; sans elle, le smoke enrôle le compte à sa première connexion
#   (et garde la clé dans son dossier temporaire, perdu à la fin : à réinitialiser ensuite par
#   `accounts reset-second-factor`). E2E_2FA_DIR=<dossier> : l'état du second facteur de A et B
#   (clé, dernier pas, codes) y est lu et tenu (a.json.2fa, b.json.2fa), pour l'appelant qui
#   rejoue le smoke contre la même instance (gates `deploiement` et `k8s`).
# E2E_PROFIL=public : parcours ALLÉGÉ et ESPACÉ, à utiliser contre un hébergeur réel. Le frontal d'un
#   hébergement mutualisé prend une rafale de refus (401, 404, chemins sensibles, gros corps) pour une
#   attaque et peut bloquer l'adresse du poste, pour tous les sites du compte. Ce profil garde
#   l'identité, le parcours, le cloisonnement, la session, quatre fichiers non servis et les en-têtes ;
#   il laisse à la répétition locale (gate `deploiement`) les entrées hostiles, la limite d'essais et
#   les chemins détournés. E2E_PAUSE=<secondes> entre deux requêtes (1 par défaut dans ce profil).
#   Un seul passage par déploiement : ne jamais l'enchaîner.
# Connexion en deux temps (mot de passe, puis code TOTP calculé par harness/connexion.py, python3
# de la bibliothèque standard) ; le serveur local reçoit une clé TODO_MFA_KEY tirée à chaque passage.
# Aucun secret ne passe en argument de commande : identifiants, cookies et jetons vont à curl par
# fichier (`-H @fichier`, `--data-binary @fichier`).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PERSISTENCE="${TODO_PERSISTENCE:-cqrs}"
T="$(mktemp -d)"; chmod 700 "$T"
cid=""
nettoyer() { [ -n "$cid" ] && docker stop "$cid" >/dev/null 2>&1; rm -rf "$T"; return 0; }
trap nettoyer EXIT
alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

if [ -n "${E2E_BASE_URL:-}" ]; then
  BASE="${E2E_BASE_URL%/}"
  LOCAL=0
  cible="$BASE"
  : "${E2E_EMAIL_A:?E2E_EMAIL_A manque (compte A du smoke)}" "${E2E_PASSWORD_A:?E2E_PASSWORD_A manque}"
  : "${E2E_EMAIL_B:?E2E_EMAIL_B manque (compte B du smoke)}" "${E2E_PASSWORD_B:?E2E_PASSWORD_B manque}"
  EMAIL_A="$E2E_EMAIL_A"; MDP_A="$E2E_PASSWORD_A"; EMAIL_B="$E2E_EMAIL_B"; MDP_B="$E2E_PASSWORD_B"
  INSCRIPTION="${E2E_REGISTRATION:-closed}"
else
  source "$ROOT/harness/ensure-images.sh"; ensure_rust_image; ensure_postgres
  BASE="http://127.0.0.1:8080"
  LOCAL=1
  cible="local, persistance=$PERSISTENCE, http=${TODO_HTTP:-actix}"
  docker run --rm -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" todo-kit-rust:local cargo build --quiet --bin server
  reset_schema
  TODO_MFA_KEY="$(alea 32)"; export TODO_MFA_KEY   # passée par l'environnement, jamais en argument
  demarrer() {  # $1… : réglages supplémentaires du conteneur
    docker run -d --rm --network host -v "$ROOT":/app -w /app "${CARGO_VOLS[@]}" "${DB_ENV[@]}" \
      -e HTTP_HOST=127.0.0.1 -e HTTP_PORT=8080 -e TODO_MIGRER=1 -e TODO_PERSISTENCE="$PERSISTENCE" -e TODO_HTTP="${TODO_HTTP:-actix}" \
      -e TODO_REGISTRATION=open -e TODO_MFA_KEY "$@" \
      todo-kit-rust:local ./target/debug/server
  }
  cid=$(demarrer)
  EMAIL_A="a-$(alea 4)@exemple.test"; MDP_A="$(alea)"; EMAIL_B="b-$(alea 4)@exemple.test"; MDP_B="$(alea)"
  INSCRIPTION=open
fi

PROFIL="${E2E_PROFIL:-complet}"
case "$PROFIL" in
  complet) PAUSE="${E2E_PAUSE:-0}" ;;
  public) PAUSE="${E2E_PAUSE:-1}"; cible="$cible, profil public" ;;
  *) echo "E2E_PROFIL : « complet » ou « public », reçu « $PROFIL »" >&2; exit 2 ;;
esac
requete() { [ "$PAUSE" = 0 ] || sleep "$PAUSE"; curl -s --max-time 30 "$@"; }
C=(requete)
JSON=(-H 'Content-Type: application/json')
for _ in $(seq 1 60); do curl -s --max-time 30 -f "$BASE/api/health" >/dev/null 2>&1 && break; sleep 0.5; [ "$PROFIL" = complet ] || sleep 4; done

fail=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; fail=1; }
assert() { if [ "$2" = "$3" ]; then ok "$1 ($3)"; else ko "$1 : attendu $2, obtenu $3"; fi; }
verifier() { if eval "$2"; then ok "$1"; else ko "$1"; fi; }
code() { "${C[@]}" -o /dev/null -w '%{http_code}' "$@"; }
# Réponse complète : corps, puis le code sur la dernière ligne.
rep() { "${C[@]}" -w '\n%{http_code}' "$@"; }
code_de() { printf '%s' "$1" | tail -n1; }
corps_de() { printf '%s' "$1" | sed '$d'; }
champ() { printf '%s' "$2" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }
# Identifiants : écrits dans un fichier à droits restreints, lus par curl (jamais en argument).
identifiants() { printf '{"email":"%s","password":"%s"}' "$2" "$3" > "$T/$1.json"; }
identifiants a "$EMAIL_A" "$MDP_A"; identifiants b "$EMAIL_B" "$MDP_B"
# Clé TOTP d'un compte déjà enrôlé (adresse en service) : à côté des identifiants, droits 600.
for compte in a b; do
  if [ -n "${E2E_2FA_DIR:-}" ]; then ln -s "$E2E_2FA_DIR/$compte.json.2fa" "$T/$compte.json.2fa"; continue; fi
  var="E2E_TOTP_${compte^^}"
  if [ -n "${!var:-}" ]; then ( umask 077; printf '{"totp":"%s"}' "${!var}" > "$T/$compte.json.2fa" ); fi
done

# Session par cookie : $1 = nom (a|b). Connexion complète, second facteur compris
# (harness/connexion.py). Écrit $T/$1.cookie (en-tête Cookie : session + anti-falsification),
# $T/$1.csrf (en-tête X-CSRF-Token) et $T/$1.poses (Set-Cookie de la réponse qui ouvre la session) ;
# affiche 200, ou le code HTTP du refus.
session() {
  [ "$PAUSE" = 0 ] || sleep "$PAUSE"
  if CONNEXION_POSES="$T/$1.poses" python3 -I -B "$ROOT/harness/connexion.py" session "$BASE" "$T/$1.json" > "$T/$1.sortie" 2> "$T/$1.refus"; then
    sed -n 1p "$T/$1.sortie" > "$T/$1.cookie"; sed -n 2p "$T/$1.sortie" > "$T/$1.csrf"
    echo 200
  else
    sed -n 's/.*→ \([0-9]*\).*/\1/p' "$T/$1.refus" | grep . || echo refus   # le code HTTP du refus
  fi
}
# Session partielle : mot de passe seul ; écrit $T/$1.p.cookie, $T/$1.p.csrf, $T/$1.p.poses ; affiche l'étape.
partielle() {
  "${C[@]}" -D "$T/$1.p.entetes" -o "$T/$1.p.corps" -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/$1.json"
  grep -i '^set-cookie:' "$T/$1.p.entetes" | tr -d '\r' > "$T/$1.p.poses" || true
  local paires; paires=$(sed -E 's/^[Ss]et-[Cc]ookie: *([^;]*).*/\1/' "$T/$1.p.poses" | grep -v '=$' | paste -sd ';' - | sed 's/;/; /g')
  printf 'Cookie: %s\n' "$paires" > "$T/$1.p.cookie"
  printf 'X-CSRF-Token: %s\n' "$(sed -nE 's/^[Ss]et-[Cc]ookie: *[^=]*todo_csrf=([^;]*).*/\1/p' "$T/$1.p.poses")" > "$T/$1.p.csrf"
  champ step "$(cat "$T/$1.p.corps")"
}
# Code TOTP calculé depuis la clé gardée par connexion.py : $1 = nom, $2 = décalage de pas par
# rapport au dernier accepté (0 : le pas déjà accepté, donc un rejeu).
code_totp() {
  python3 -I -B -c 'import json, runpy, sys
m = runpy.run_path(sys.argv[1]); d = json.load(open(sys.argv[2]))
print(m["code_totp"](d["totp"], d["dernier_pas"] + int(sys.argv[3])))' "$ROOT/harness/connexion.py" "$T/$1.json.2fa" "$2"
}
recuperation() {  # $1 = nom, $2 = rang du code de récupération
  python3 -I -B -c 'import json, sys; print(json.load(open(sys.argv[1]))["recuperation"][int(sys.argv[2])])' "$T/$1.json.2fa" "$2"
}
# Jeton porteur délivré depuis la session $1 : écrit $T/$1.h (en-tête Authorization), affiche le code.
jeton() {
  local r; r=$(rep -H "@$T/$1.cookie" -H "@$T/$1.csrf" -X POST "$BASE/api/auth/token")
  printf 'Authorization: Bearer %s\n' "$(champ token "$(corps_de "$r")")" > "$T/$1.h"
  code_de "$r"
}

echo "— identité : sans jeton ni session, tout est refusé (401)"
sans=$(rep "$BASE/api/todos")
assert "GET /api/todos sans identité → 401" 401 "$(code_de "$sans")"
assert "POST /api/todos sans identité → 401" 401 "$(code -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"intrus"}')"
if [ "$PROFIL" = complet ]; then
  assert "GET /api/todos/{id} sans identité → 401" 401 "$(code "$BASE/api/todos/un-id")"
  assert "PATCH /api/todos/{id} sans identité → 401" 401 "$(code -X PATCH "$BASE/api/todos/un-id")"
  assert "DELETE /api/todos/{id} sans identité → 401" 401 "$(code -X DELETE "$BASE/api/todos/un-id")"
  assert "en-tête Authorization d'un autre schéma → 401" 401 "$(code -H 'Authorization: Basic YTpi' "$BASE/api/todos")"
fi
assert "jeton porteur jamais délivré → 401" 401 "$(code -H 'Authorization: Bearer jamais-delivre' "$BASE/api/todos")"
verifier "le refus ne contient aucun todo" "! corps_de \"\$sans\" | grep -q '\"items\"'"
assert "GET /api/auth/config → 200" 200 "$(code "$BASE/api/auth/config")"
verifier "identité interne annoncée" "\"\${C[@]}\" \"$BASE/api/auth/config\" | grep -q '\"mode\":\"interne\"'"

echo "— comptes"
if [ "$INSCRIPTION" = open ]; then
  assert "POST /api/auth/register (A) → 201" 201 "$(code -X POST "$BASE/api/auth/register" "${JSON[@]}" --data-binary "@$T/a.json")"
  assert "POST /api/auth/register (B) → 201" 201 "$(code -X POST "$BASE/api/auth/register" "${JSON[@]}" --data-binary "@$T/b.json")"
  assert "inscription, courriel déjà pris → 409" 409 "$(code -X POST "$BASE/api/auth/register" "${JSON[@]}" --data-binary "@$T/a.json")"
  identifiants court "court-$(alea 4)@exemple.test" "court"
  assert "inscription, mot de passe trop court → 400" 400 "$(code -X POST "$BASE/api/auth/register" "${JSON[@]}" --data-binary "@$T/court.json")"
  printf '{"email":"x-%s@exemple.test","password":"%s","role":"admin"}' "$(alea 4)" "$(alea)" > "$T/intrus.json"
  assert "inscription, champ inconnu → 400 (désérialisation stricte)" 400 "$(code -X POST "$BASE/api/auth/register" "${JSON[@]}" --data-binary "@$T/intrus.json")"
else
  identifiants nouveau "nouveau-$(alea 4)@exemple.test" "$(alea)"
  assert "inscription fermée sur ce déploiement → 403" 403 "$(code -X POST "$BASE/api/auth/register" "${JSON[@]}" --data-binary "@$T/nouveau.json")"
fi

echo "— sessions et jetons porteurs (clients d'API)"
assert "POST /api/auth/login (A) → 200" 200 "$(session a)"
assert "POST /api/auth/login (B) → 200" 200 "$(session b)"
assert "POST /api/auth/token depuis la session de A → 200" 200 "$(jeton a)"
assert "POST /api/auth/token depuis la session de B → 200" 200 "$(jeton b)"
A=(-H "@$T/a.h"); B=(-H "@$T/b.h")

echo "— second facteur (ADR-009) : connexion en deux temps"
verifier "sonde de santé : réglage du second facteur annoncé" "\"\${C[@]}\" \"$BASE/api/health\" | grep -q '\"secondFactor\":\"${E2E_SECOND_FACTEUR:-exige}\"'"
if [ "${E2E_SECOND_FACTEUR:-exige}" = exige ]; then
  verifier "A a son facteur actif (clé gardée par le harnais)" "[ -s '$T/a.json.2fa' ]"
  assert "mot de passe juste, facteur actif → étape « mfa »" mfa "$(partielle a)"
  P=(-H "@$T/a.p.cookie")
  verifier "session partielle sur son propre cookie, sans cookie de session" \
    "grep -qiE 'todo_preauth=[^;]+;.*httponly' '$T/a.p.poses' && ! grep -qiE 'todo_session=[^;]+' '$T/a.p.poses'"
  assert "session partielle : GET /api/todos → 401" 401 "$(code "${P[@]}" "$BASE/api/todos")"
  assert "session partielle : POST /api/auth/token → 401 (aucun jeton sur le mot de passe)" 401 "$(code "${P[@]}" -H "@$T/a.p.csrf" -X POST "$BASE/api/auth/token")"
  assert "vérification sans en-tête anti-falsification → 403" 403 "$(code "${P[@]}" -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" -d '{"code":"000000"}')"
  assert "vérification par jeton porteur → 401 (jamais un jeton porteur)" 401 "$(code "${A[@]}" -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" -d '{"code":"000000"}')"
  assert "code faux → 401" 401 "$(code "${P[@]}" -H "@$T/a.p.csrf" -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" -d '{"code":"000000"}')"
  printf '{"code":"%s"}' "$(code_totp a 0)" > "$T/rejeu.json"
  assert "code du pas déjà accepté (rejeu) → 401" 401 "$(code "${P[@]}" -H "@$T/a.p.csrf" -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" --data-binary "@$T/rejeu.json")"
  assert "enrôler de nouveau, facteur actif → 401 (la session « mfa » n'ouvre pas l'enrôlement)" 401 "$(code "${P[@]}" -H "@$T/a.p.csrf" -X POST "$BASE/api/auth/second-factor/enrolment")"
  if [ "$LOCAL" = 1 ]; then
    printf '{"code":"%s"}' "$(recuperation a 0 | tr 'a-z-' 'A-Z ')" > "$T/recup.json"
    assert "code de récupération (majuscules, espaces) → 200" 200 "$(code "${P[@]}" -H "@$T/a.p.csrf" -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" --data-binary "@$T/recup.json")"
    assert "la session partielle consommée ne sert plus → 401" 401 "$(code "${P[@]}" -H "@$T/a.p.csrf" -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" --data-binary "@$T/recup.json")"
    partielle a >/dev/null
    assert "le même code de récupération, une seconde fois → 401" 401 "$(code "${P[@]}" -H "@$T/a.p.csrf" -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" --data-binary "@$T/recup.json")"
    printf '{"code":"%s"}' "$(recuperation a 1)" > "$T/recup2.json"
    assert "un autre code de récupération → 200 (et le verrou revient à zéro)" 200 "$(code "${P[@]}" -H "@$T/a.p.csrf" -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" --data-binary "@$T/recup2.json")"
  fi  # Une connexion complète remet le verrou de A à zéro (les refus ci-dessus y sont comptés, ADR-009).
  assert "connexion complète de A (mot de passe, code) → 200" 200 "$(session a)"
fi
assert "jeton porteur depuis un jeton porteur → 403 (seulement depuis une session)" 403 "$(code "${A[@]}" -X POST "$BASE/api/auth/token")"
identifiants faux "$EMAIL_A" "$(alea)"
identifiants inconnu "inconnu-$(alea 4)@exemple.test" "$(alea)"
faux=$(rep -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/faux.json")
inconnu=$(rep -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/inconnu.json")
assert "mauvais mot de passe → 401" 401 "$(code_de "$faux")"
assert "compte inconnu → 401" 401 "$(code_de "$inconnu")"
verifier "« compte inconnu » et « mauvais mot de passe » : réponses identiques" "[ \"\$faux\" = \"\$inconnu\" ]"
assert "GET /api/auth/me (jeton de A) → 200" 200 "$(code "${A[@]}" "$BASE/api/auth/me")"
# Contre une adresse en service, les comptes peuvent déjà porter des todos : on compte avant.
compter() { "${C[@]}" "$@" "$BASE/api/todos" | { grep -o '"id"' || true; } | wc -l; }
avant_a=$(compter "${A[@]}"); avant_b=$(compter "${B[@]}")

echo "— parcours de référence (compte A) : créer → lister → lire → basculer → supprimer"
cree=$(rep "${A[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"acheter du pain"}')
id=$(champ id "$(corps_de "$cree")")
assert "POST /api/todos → 201" 201 "$(code_de "$cree")"
seconde=$(rep "${A[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"seconde"}')
id2=$(champ id "$(corps_de "$seconde")")
assert "POST /api/todos (seconde) → 201" 201 "$(code_de "$seconde")"
assert "POST libellé vide → 400" 400 "$(code "${A[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"  "}')"
assert "POST champ inconnu → 400 (désérialisation stricte)" 400 "$(code "${A[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"x","foo":1}')"
assert "GET /api/todos → 200" 200 "$(code "${A[@]}" "$BASE/api/todos")"
assert "GET /api/todos/{id} → 200" 200 "$(code "${A[@]}" "$BASE/api/todos/$id")"
assert "PATCH /api/todos/{id} → 200" 200 "$(code "${A[@]}" -X PATCH "$BASE/api/todos/$id")"
assert "PATCH id inconnu → 404" 404 "$(code "${A[@]}" -X PATCH "$BASE/api/todos/inconnu")"
assert "DELETE /api/todos/{id} → 200" 200 "$(code "${A[@]}" -X DELETE "$BASE/api/todos/$id")"
assert "DELETE id inconnu → 404" 404 "$(code "${A[@]}" -X DELETE "$BASE/api/todos/inconnu")"

if [ "$PROFIL" = complet ]; then
echo "— entrées hostiles : refusées à la validation, jamais par une erreur 500"
assert "JSON mal formé sans identité → 401 (l'identité d'abord)" 401 "$(code -X POST "$BASE/api/todos" "${JSON[@]}" -d '{pas du json')"
assert "JSON mal formé avec identité → 400" 400 "$(code "${A[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{pas du json')"
assert "corps JSON annoncé en text/plain → 400" 400 "$(code "${A[@]}" -X POST "$BASE/api/todos" -H 'Content-Type: text/plain' -d '{"title":"x"}')"
assert "libellé avec un octet NUL → 400" 400 "$(code "${A[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"a\u0000b"}')"
assert "libellé avec un demi-codet isolé → 400" 400 "$(code "${A[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"\ud800"}')"
for verbe in GET PATCH DELETE; do
  assert "$verbe d'un identifiant avec un octet NUL → 404" 404 "$(code "${A[@]}" -X "$verbe" "$BASE/api/todos/a%00b")"
done
printf '{"email":"a\\u0000@exemple.test","password":"%s"}' "$(alea)" > "$T/nul.json"
assert "connexion, courriel avec un octet NUL → 401" 401 "$(code -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/nul.json")"
printf '{"email":"%s","password":"%s"}' "$EMAIL_A" "$(alea 100)" > "$T/long.json"
assert "connexion, mot de passe de 200 caractères → 401 (refusé avant hachage)" 401 "$(code -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/long.json")"
printf '{"email":"%s","password":"%s"}' "$EMAIL_A" "$(alea 10000)" > "$T/enorme.json"
assert "corps de 20 Ko → 413" 413 "$(code -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/enorme.json")"
assert "connexion envoyée en text/plain (formulaire d'un autre site) → 400" 400 "$(code -X POST "$BASE/api/auth/login" -H 'Content-Type: text/plain' --data-binary "@$T/a.json")"
assert "le compte A n'est pas verrouillé par ces refus → 200" 200 "$(code -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/a.json")"
fi

echo "— cloisonnement par propriétaire"
de_b=$(champ id "$(corps_de "$(rep "${B[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"todo de B"}')")")
liste_a=$("${C[@]}" "${A[@]}" "$BASE/api/todos")
verifier "A liste son todo" "printf '%s' \"\$liste_a\" | grep -q '\"id\":\"$id2\"'"
verifier "A ne voit pas le todo de B" "[ -n '$de_b' ] && ! printf '%s' \"\$liste_a\" | grep -q '$de_b'"
verifier "la vue d'un todo ne porte aucun propriétaire" "! printf '%s' \"\$liste_a\" | grep -qi 'owner'"
for verbe in GET PATCH DELETE; do
  autrui=$(rep "${A[@]}" -X "$verbe" "$BASE/api/todos/$de_b")
  inconnu=$(rep "${A[@]}" -X "$verbe" "$BASE/api/todos/inconnu")
  assert "$verbe du todo de B par A → 404" 404 "$(code_de "$autrui")"
  verifier "$verbe : réponse identique à celle d'un identifiant inexistant" "[ \"\$autrui\" = \"\$inconnu\" ]"
done
relu=$("${C[@]}" "${B[@]}" "$BASE/api/todos/$de_b")
verifier "le todo de B est intact (ni basculé, ni supprimé)" "printf '%s' \"\$relu\" | grep -q '\"done\":false'"
if [ "$PROFIL" = complet ]; then intrus_essayes="owner_id ownerId owner"; else intrus_essayes="owner_id"; fi
for intrus in $intrus_essayes; do
  assert "POST avec le champ « $intrus » désignant B → 400" 400 \
    "$(code "${A[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d "{\"title\":\"pour B\",\"$intrus\":\"$de_b\"}")"
done
verifier "aucun todo n'a été créé pour B, ni par l'appel sans identité" \
  "[ \"\$(compter \"\${B[@]}\")\" = $((avant_b + 1)) ]"
verifier "A n'a que son todo (rien créé par les requêtes rejetées)" \
  "[ \"\$(compter \"\${A[@]}\")\" = $((avant_a + 1)) ]"

echo "— session par cookie (front) et double soumission"
pose=$(grep -i 'todo_session=' "$T/a.poses" | head -1)
csrf_pose=$(grep -i 'todo_csrf=' "$T/a.poses" | head -1)
S=(-H "@$T/a.cookie"); X=(-H "@$T/a.csrf")
verifier "cookie de session HttpOnly" "printf '%s' \"\$pose\" | grep -qi 'httponly'"
verifier "cookies SameSite=Strict" "printf '%s' \"\$pose\" | grep -qi 'samesite=strict' && printf '%s' \"\$csrf_pose\" | grep -qi 'samesite=strict'"
verifier "cookies Path=/ et sans Domain" "printf '%s\n%s' \"\$pose\" \"\$csrf_pose\" | grep -ci 'path=/' | grep -qx 2 && ! printf '%s%s' \"\$pose\" \"\$csrf_pose\" | grep -qi 'domain='"
verifier "cookie anti-falsification lisible par la page (pas HttpOnly)" "! printf '%s' \"\$csrf_pose\" | grep -qi 'httponly'"
if [ "${E2E_COOKIE_SECURE:-1}" = 1 ]; then
  verifier "cookies Secure, noms préfixés __Host-" \
    "printf '%s' \"\$pose\" | grep -qi '; *secure' && printf '%s' \"\$pose\" | grep -q '__Host-' && printf '%s' \"\$csrf_pose\" | grep -q '__Host-'"
fi
assert "GET /api/auth/me avec le cookie → 200" 200 "$(code "${S[@]}" "$BASE/api/auth/me")"
assert "GET /api/todos avec le cookie, sans en-tête (lecture) → 200" 200 "$(code "${S[@]}" "$BASE/api/todos")"
par_cookie=$(rep "${S[@]}" "${X[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"par le front"}')
assert "POST avec le cookie et l'en-tête anti-falsification → 201" 201 "$(code_de "$par_cookie")"
id3=$(champ id "$(corps_de "$par_cookie")")
assert "POST avec le cookie, sans en-tête anti-falsification → 403" 403 "$(code "${S[@]}" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"csrf"}')"
assert "POST avec le cookie, en-tête faux → 403" 403 "$(code "${S[@]}" -H "X-CSRF-Token: $(alea 32)" -X POST "$BASE/api/todos" "${JSON[@]}" -d '{"title":"csrf"}')"
assert "DELETE avec le cookie, sans en-tête → 403" 403 "$(code "${S[@]}" -X DELETE "$BASE/api/todos/$id3")"
assert "en-tête de la session B sur le cookie de A → 403" 403 "$(code "${S[@]}" -H "@$T/b.csrf" -X DELETE "$BASE/api/todos/$id3")"
sed -E 's/^Cookie: *[^=]*todo_session=([^;]*).*/Authorization: Bearer \1/' "$T/a.cookie" > "$T/session-en-jeton.h"
assert "la valeur du cookie ne vaut pas jeton porteur → 401" 401 "$(code -H "@$T/session-en-jeton.h" "$BASE/api/todos")"
assert "DELETE avec le cookie et l'en-tête (nettoyage) → 200" 200 "$(code "${S[@]}" "${X[@]}" -X DELETE "$BASE/api/todos/$id3")"
assert "POST /api/auth/logout (cookie, sans en-tête) → 403" 403 "$(code "${S[@]}" -X POST "$BASE/api/auth/logout")"
"${C[@]}" -D "$T/logout.entetes" -o /dev/null "${S[@]}" "${X[@]}" -X POST "$BASE/api/auth/logout"
assert "POST /api/auth/logout (cookie) → 200" 200 "$(sed -n '1s/^HTTP[^ ]* \([0-9]*\).*/\1/p' "$T/logout.entetes")"
verifier "la déconnexion efface les trois cookies (session, anti-falsification, session partielle)" "[ \"\$(grep -ciE '^set-cookie: *[^=]*todo_(session|csrf|preauth)=;.*max-age=0' '$T/logout.entetes')\" = 3 ]"
assert "après déconnexion, le cookie est refusé → 401" 401 "$(code "${S[@]}" "$BASE/api/todos")"
assert "le jeton porteur de A survit à la fin de sa session → 200" 200 "$(code "${A[@]}" "$BASE/api/auth/me")"
assert "POST /api/auth/logout (session de B) → 200" 200 "$(code -H "@$T/b.cookie" -H "@$T/b.csrf" -X POST "$BASE/api/auth/logout")"

if [ "$PROFIL" = complet ] && [ "$INSCRIPTION" = open ]; then
echo "— limite d'essais de connexion (comptes jetables : A et B ne sont pas verrouillés)"
identifiants limite "limite-$(alea 6)@exemple.test" "$(alea)"
code -X POST "$BASE/api/auth/register" "${JSON[@]}" --data-binary "@$T/limite.json" >/dev/null
identifiants sans-compte "sans-compte-$(alea 6)@exemple.test" "$(alea)"
for sujet in limite sans-compte; do
  sed -E 's/"password":"[^"]*"/"password":"mauvais mot de passe !"/' "$T/$sujet.json" > "$T/$sujet-faux.json"
  essais=""
  for _ in 1 2 3 4 5; do essais="$essais$(code -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/$sujet-faux.json") "; done
  assert "$sujet : cinq essais échoués → 401 chacun" "401 401 401 401 401 " "$essais"
  sixieme=$(rep -D "$T/$sujet.429" -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/$sujet.json")
  assert "$sujet : sixième essai, même avec le bon mot de passe → 429" 429 "$(code_de "$sixieme")"
  verifier "$sujet : le refus annonce Retry-After" "grep -qi '^retry-after: *[0-9]' '$T/$sujet.429'"
done
ok "un courriel sans compte se verrouille comme un compte : le verrou ne dit pas qui a un compte"
assert "le compte A n'est pas verrouillé par ces essais → 200" 200 "$(code "${A[@]}" "$BASE/api/auth/me")"
fi

echo "— seuls public/ et l'API sont servis"
chemins="/.env /.git/config /.git/ /Cargo.toml /Cargo.lock /src/main.rs /database/
  /database/migrations/pending/0001_create_todos.up.sql /lancer.sh /server /accounts
  /%2e%2e/Cargo.toml /..%2f.env /../src/main.rs"
[ "$PROFIL" = complet ] || chemins="/.env /Cargo.toml /database/migrations/pending/0001_create_todos.up.sql /lancer.sh"
for chemin in $chemins; do
  r=$(rep --path-as-is "$BASE$chemin")
  c=$(code_de "$r")
  case "$c" in 400|403|404) bon=1 ;; *) bon=0 ;; esac
  if printf '%s' "$r" | grep -qE 'DATABASE_URL|CREATE TABLE|\[package\]|actix_web|fn main'; then bon=0; fi
  if [ "$bon" = 1 ]; then ok "$chemin n'est pas servi ($c)"; else ko "$chemin : réponse $c, ou contenu de fichier renvoyé"; fi
done
assert "la page du front est servie → 200" 200 "$(code "$BASE/")"

echo "— en-têtes de sécurité émis par l'application"
cas_entetes=("page:/" "API:/api/health" "refus 401:/api/todos" "fichier absent:/introuvable")
[ "$PROFIL" = complet ] || cas_entetes=("page:/" "API:/api/health")
# @security SEC-K19 : en-têtes de sécurité sur les réponses (docs/modele-de-menaces.md).
for cas in "${cas_entetes[@]}"; do
  nom="${cas%%:*}"; chemin="${cas#*:}"
  "${C[@]}" -D "$T/entetes" -o /dev/null "$BASE$chemin"
  for entete in strict-transport-security x-content-type-options referrer-policy; do
    verifier "$nom ($chemin) : $entete" "grep -qi '^$entete:' '$T/entetes'"
  done
  verifier "$nom ($chemin) : interdiction d'inclusion en cadre" \
    "grep -qi '^x-frame-options: *DENY' '$T/entetes' && grep -i '^content-security-policy:' '$T/entetes' | grep -q \"frame-ancestors 'none'\""
done

echo "— nettoyage : le smoke ne laisse ni todo ni jeton"
assert "DELETE de la seconde tâche de A → 200" 200 "$(code "${A[@]}" -X DELETE "$BASE/api/todos/$id2")"
assert "DELETE du todo de B → 200" 200 "$(code "${B[@]}" -X DELETE "$BASE/api/todos/$de_b")"
verifier "A et B retrouvent leur nombre de todos de départ" "[ \"\$(compter \"\${A[@]}\")\" = $avant_a ] && [ \"\$(compter \"\${B[@]}\")\" = $avant_b ]"
assert "POST /api/auth/logout (jeton de A) → 200" 200 "$(code "${A[@]}" -X POST "$BASE/api/auth/logout")"
assert "le jeton révoqué de A est refusé → 401" 401 "$(code "${A[@]}" "$BASE/api/todos")"
assert "POST /api/auth/logout (jeton de B) → 200" 200 "$(code "${B[@]}" -X POST "$BASE/api/auth/logout")"

if [ "$LOCAL" = 1 ]; then
  echo "— aucun mot de passe ni jeton en clair, en base ou dans le journal (local)"
  verifier "table des comptes : hachage Argon2id pour chaque compte" \
    "[ \"\$(kit_sql \"SELECT COUNT(*) FROM accounts WHERE password_hash NOT LIKE '\\\$argon2id\\\$%'\")\" = 0 ] && [ \"\$(kit_sql 'SELECT COUNT(*) FROM accounts')\" -ge 2 ]"
  docker logs "$cid" > "$T/journal" 2>&1
  { kit_sql "SELECT accounts::text FROM accounts"; kit_sql "SELECT auth_tokens::text FROM auth_tokens"; kit_sql "SELECT login_attempts::text FROM login_attempts"
    kit_sql "SELECT second_factors::text FROM second_factors"; kit_sql "SELECT recovery_codes::text FROM recovery_codes"; } > "$T/base"
  {
    printf '%s\n%s\n' "$MDP_A" "$MDP_B"
    sed 's/^Authorization: Bearer //' "$T/a.h"
    sed -nE 's/.*todo_session=([^;]*).*/\1/p' "$T/a.cookie"
    # Second facteur : la clé TOTP et les codes de récupération ne sont jamais en clair.
    python3 -I -B -c 'import json, sys; d = json.load(open(sys.argv[1])); print(d["totp"]); print("\n".join(c.replace("-", "") for c in d["recuperation"]))' "$T/a.json.2fa"
  } > "$T/secrets"
  verifier "ni mot de passe ni jeton en clair dans la base" "! grep -qFf '$T/secrets' '$T/base'"
  verifier "ni mot de passe ni jeton dans le journal du serveur" "[ -s '$T/journal' ] && ! grep -qFf '$T/secrets' '$T/journal'"
  verifier "adaptateur HTTP servi : ${TODO_HTTP:-actix}" "grep -q 'écoute sur .*, http ${TODO_HTTP:-actix},' '$T/journal'"
  verifier "les essais de connexion ne gardent aucun courriel" "! kit_sql 'SELECT subject FROM login_attempts' | grep -q '@'"
  verifier "second facteur : A a un facteur actif et dix codes, dont deux utilisés" \
    "[ \"\$(kit_sql \"SELECT COUNT(*) FROM second_factors f JOIN accounts a ON a.id = f.account_id WHERE f.active\")\" -ge 2 ] && [ \"\$(kit_sql 'SELECT COUNT(*) FROM recovery_codes WHERE used_at IS NOT NULL')\" = 2 ]"

  echo "— erreur de base de données : réponse générique (local)"
  docker stop "$cid" >/dev/null
  cid=$(demarrer -e TODO_MIGRER=0 -e DB_PORT=1)   # aucun serveur de bases sur ce port
  for _ in $(seq 1 60); do [ "$(code "$BASE/api/health")" != 000 ] && break; sleep 0.5; done
  panne=$(rep -X POST "$BASE/api/auth/login" "${JSON[@]}" --data-binary "@$T/a.json")
  assert "base injoignable → 500" 500 "$(code_de "$panne")"
  verifier "corps générique, sans trace ni identifiant" \
    "[ \"\$(corps_de \"\$panne\")\" = '{\"error\":\"Erreur interne.\"}' ] && ! printf '%s' \"\$panne\" | grep -qiE 'sqlx|panicked|$KIT_DB|127\\.0\\.0\\.1|connection'"
  assert "sonde de santé, base injoignable → 503" 503 "$(code "$BASE/api/health")"
  "${C[@]}" -D "$T/entetes" -o /dev/null "$BASE/api/todos"
  verifier "en-têtes de sécurité présents sur l'erreur" "grep -qi '^x-content-type-options:' '$T/entetes'"
  docker logs "$cid" > "$T/journal-panne" 2>&1
  verifier "le journal de la panne ne contient pas le mot de passe de la base" "! grep -qF 'password=$KIT_DB' '$T/journal-panne'"
fi

echo ""
if [ "$fail" = 0 ]; then echo "e2e (smoke HTTP, $cible): 🟢"; else echo "e2e ($cible): 🔴"; fi
exit "$fail"
