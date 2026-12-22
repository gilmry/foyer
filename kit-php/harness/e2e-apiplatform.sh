#!/usr/bin/env bash
# Gate `e2e` — adaptateur HTTP de RÉFÉRENCE (API Platform / Symfony).
#
# Parcours de référence (créer → lister → basculer → supprimer) et les cinq scénarios de l'issue
# #31 (cloisonnement, 401 sans identité, 404 indiscernable, propriétaire jamais lu dans la requête,
# mots de passe jamais en clair), par les DEUX mécanismes : session par cookie et jeton porteur.
# Plus : en-têtes de sécurité, rien hors de public/, CSRF, limitation des essais, documentation
# OpenAPI des schémas de sécurité, 503 générique.
#
#   bash harness/e2e-apiplatform.sh                        # local : Docker, base remise à zéro
#   TODO_PERSISTENCE=doctrine bash harness/e2e-apiplatform.sh
#   E2E_BASE_URL=https://… E2E_A_EMAIL=… E2E_A_PASSWORD=… E2E_B_EMAIL=… E2E_B_PASSWORD=… \
#     bash harness/e2e-apiplatform.sh                      # distant : ni Docker ni remise à zéro
# Les deux comptes du mode distant se créent par `php bin/account.php create <courriel>`. Un troisième,
# jetable (E2E_C_EMAIL, E2E_C_PASSWORD), est effacé par l'API (SEC-K46) ; sans lui, ce bloc est dit non joué.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/lib-e2e.sh"
PERSISTENCE="${TODO_PERSISTENCE:-cqrs}"
E2E_CREES=(); E2E_CREES_B=(); A=(); B=()
JA="$E2E_TMP/a.jar"; JB="$E2E_TMP/b.jar"
E2E_SESSIONS=("$JA" "$JB"); E2E_JETONS_EMIS=("$E2E_TMP/a.hdr" "$E2E_TMP/b.hdr")

if [ "$E2E_REMOTE" = 0 ]; then
  source "$ROOT/harness/ensure-images.sh"; ensure_php_image; ensure_vendor; ensure_mysql
  trap 'e2e_menage; kit_stop' EXIT
  kit_reset_db
  kit_serve apiplatform "$PERSISTENCE"
  E2E_EXPECT_PERSISTENCE="$PERSISTENCE"
  A_EMAIL="a-$RANDOM@exemple.test"; A_PASS="$(openssl rand -hex 16)"
  B_EMAIL="b-$RANDOM@exemple.test"; B_PASS="$(openssl rand -hex 16)"
else
  trap e2e_menage EXIT
  : "${E2E_A_EMAIL:?mode distant : E2E_A_EMAIL, E2E_A_PASSWORD, E2E_B_EMAIL, E2E_B_PASSWORD requis}"
  A_EMAIL="$E2E_A_EMAIL"; A_PASS="${E2E_A_PASSWORD:?}"; B_EMAIL="${E2E_B_EMAIL:?}"; B_PASS="${E2E_B_PASSWORD:?}"
fi
connexion() { identifiants "$1" "$2" | corps "$3" -X POST "$BASE/api/$4" "${JSON[@]}" "${ORIGINE[@]}" --data-binary @- "${@:5}"; }
f="$E2E_TMP/r"; g="$E2E_TMP/r2"

echo "▶ sonde, en-têtes (SEC-K12), rien hors de public/"
e2e_sante apiplatform
e2e_entetes
e2e_hors_public

echo "▶ création de compte (inscription « $E2E_REGISTRATION »)"
if [ "$E2E_REGISTRATION" = open ]; then
  assert "POST /api/register → 202" 202 "$(connexion "$A_EMAIL" "$A_PASS" "$f" register)"
  if grep -qi 'password\|hash\|"id"' "$f"; then ko "la réponse d'inscription porte un mot de passe, un hachage ou un identifiant"; else ok "la réponse d'inscription ne porte ni mot de passe, ni hachage, ni identifiant"; fi
  # Courriel déjà pris : MÊME réponse (aucun 409 qui révélerait le compte), et le mot de passe d'origine reste le bon.
  assert "POST /api/register, courriel déjà pris → 202 aussi" 202 "$(connexion "$A_EMAIL" "autre-mot-de-passe-$RANDOM" "$g" register)"
  verifier "SEC-K23 inscription : même corps que le compte existe ou non" cmp -s "$f" "$g"
  assert "POST /api/register, mot de passe trop court → 422" 422 "$(connexion "c-$RANDOM@exemple.test" court "$f" register)"
  assert "POST /api/register, champ inconnu → 400" 400 "$(code -X POST "$BASE/api/register" "${JSON[@]}" "${ORIGINE[@]}" -d '{"email":"d@exemple.test","password":"un-mot-de-passe-long","role":"admin"}')"
else
  assert "inscription fermée : POST /api/register → 403" 403 "$(connexion "ferme-$RANDOM@exemple.test" "un-mot-de-passe-long" "$f" register)"
fi
if [ "$E2E_REMOTE" = 0 ]; then
  # Le second compte par la commande, mot de passe sur l'entrée standard : même hachage, autre chemin.
  if printf '%s\n' "$B_PASS" | kit_php php bin/account.php create "$B_EMAIL" >/dev/null 2>&1; then
    ok "php bin/account.php create (mot de passe lu sur l'entrée standard)"
  else
    ko "php bin/account.php create (mot de passe lu sur l'entrée standard)"
  fi
fi

echo "▶ @negative SEC-K08 — sans identité"
[ "$E2E_REMOTE" = 0 ] && AVANT="$(e2e_compte_todos)"
e2e_sans_identite 00000000-0000-4000-8000-000000000000
[ "$E2E_REMOTE" = 0 ] && assert "aucun cas d'usage exécuté par les requêtes refusées (lignes de todos inchangées)" "$AVANT" "$(e2e_compte_todos)"
curl -s -o /dev/null -D "$f" "$BASE/api/todos"
if grep -qi '^set-cookie:' "$f"; then ko "un refus 401 pose un cookie de session"; else ok "un refus 401 ne pose aucun cookie"; fi

echo "▶ connexion par session (cookie)"
assert "POST /api/login, mauvais mot de passe → 401" 401 "$(connexion "$A_EMAIL" "pas-le-bon-$RANDOM" "$f" login)"
if e2e_complet; then
  assert "POST /api/login, compte inconnu → 401" 401 "$(connexion "inconnu-$RANDOM@exemple.test" "pas-le-bon-$RANDOM" "$g" login)"
  verifier "SEC-K05 même réponse pour « compte inconnu » et « mauvais mot de passe »" cmp -s "$f" "$g"
  assert "POST /api/login sans origine → 403 (CSRF)" 403 "$(identifiants "$A_EMAIL" "$A_PASS" | code -X POST "$BASE/api/login" "${JSON[@]}" --data-binary @-)"
fi
assert "SEC-K10 POST /api/login, origine étrangère → 403 (CSRF)" 403 "$(identifiants "$A_EMAIL" "$A_PASS" | code -X POST "$BASE/api/login" "${JSON[@]}" -H 'Origin: https://pirate.exemple' --data-binary @-)"
echo "▶ SEC-K36 connexion en deux temps : le mot de passe juste n'ouvre qu'une session partielle"
assert "A : POST /api/login → 200" 200 "$(connexion "$A_EMAIL" "$A_PASS" "$f" login -c "$JA" -D "$E2E_TMP/login.h")"
verifier "A : le mot de passe seul n'ouvre pas la session (étape « enrolement » ou « mfa »)" grep -qE '"step":"(enrolement|mfa)"' "$f"
verifier "SEC-K10 cookie de session partielle : HttpOnly" grep -qiE '^set-cookie: kit_preauth=.*; *httponly' "$E2E_TMP/login.h"
verifier "cookie de session partielle : SameSite=Strict, cantonné à /api/auth/second-factor" \
  grep -qiE '^set-cookie: kit_preauth=.*path=/api/auth/second-factor.*samesite=strict' "$E2E_TMP/login.h"
case "$BASE" in
  https://*) verifier "cookie de session partielle : Secure" grep -qiE '^set-cookie: kit_preauth=.*; *secure' "$E2E_TMP/login.h" ;;
  *) echo "  · drapeau Secure non vérifié : adresse en http" ;;
esac
if [ "$E2E_REMOTE" = 0 ]; then
  echo "▶ SEC-K01 migration douce (foyer#48) : un ancien bcrypt est rehaché en Argon2id à la connexion"
  D_EMAIL="d-$RANDOM@exemple.test"; D_PASS="$(openssl rand -hex 16)"
  printf '%s\n' "$D_PASS" | kit_php php bin/account.php create "$D_EMAIL" >/dev/null 2>&1 || ko "création du compte à rehacher"
  assert "compte posé avec un ancien bcrypt" "ALGO=bcrypt" "$(printf '%s\n' "$D_PASS" | kit_php php harness/dump-auth.php ancien-bcrypt "$D_EMAIL")"
  assert "D : mauvais mot de passe → 401" 401 "$(connexion "$D_EMAIL" "pas-le-bon-$RANDOM" "$g" login)"
  assert "@negative un mot de passe faux ne rehache rien" "ALGO=bcrypt" "$(kit_php php harness/dump-auth.php algo "$D_EMAIL")"
  assert "D : bon mot de passe sur l'ancien bcrypt → 200" 200 "$(connexion "$D_EMAIL" "$D_PASS" "$g" login)"
  assert "le hachage est devenu Argon2id" "ALGO=argon2id" "$(kit_php php harness/dump-auth.php algo "$D_EMAIL")"
  assert "D : le même mot de passe ouvre encore la connexion → 200" 200 "$(connexion "$D_EMAIL" "$D_PASS" "$g" login)"
fi
assert "@negative la session partielle n'ouvre pas /api/me → 401" 401 "$(code "$BASE/api/me" -b "$JA")"
assert "@negative la session partielle ne délivre pas de jeton → 401" 401 "$(code -X POST "$BASE/api/tokens" -b "$JA" "${ORIGINE[@]}")"
assert "@negative code d'enrôlement sans session partielle → 401" 401 \
  "$(code -X POST "$BASE/api/auth/second-factor/enrolment/confirm" "${JSON[@]}" "${ORIGINE[@]}" -d '{"code":"123456"}')"
rm -f "$JA"
e2e_session a "$A_EMAIL" "$A_PASS" "$JA"
e2e_session b "$B_EMAIL" "$B_PASS" "$JB"
verifier "SEC-K10 cookie de session complète : HttpOnly" grep -qiE '^set-cookie: kit_session=[^;]+;.*httponly' "$E2E_TMP/session.a.ouverte.h"
verifier "cookie de session complète : SameSite=Strict" grep -qiE '^set-cookie: kit_session=[^;]+;.*samesite=strict' "$E2E_TMP/session.a.ouverte.h"
verifier "la session partielle est effacée à l'ouverture de la session" grep -qiE '^set-cookie: kit_preauth=(deleted)?;' "$E2E_TMP/session.a.ouverte.h"
assert "A : GET /api/me → 200" 200 "$(corps "$f" "$BASE/api/me" -b "$JA")"
verifier "A : /api/me rend son courriel" grep -qF "\"$A_EMAIL\"" "$f"

echo "▶ SEC-K36 SEC-K37 second passage : code TOTP, code de récupération à usage unique"
J2="$E2E_TMP/a2.jar"; E2E_SESSIONS+=("$J2")
assert "A : POST /api/login → 200" 200 "$(connexion "$A_EMAIL" "$A_PASS" "$f" login -c "$J2")"
verifier "A, enrôlé : étape rendue « mfa »" grep -qF '"step":"mfa"' "$f"
assert "@negative code faux → 401" 401 "$(code -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" "${ORIGINE[@]}" -b "$J2" -d '{"code":"000000"}')"
RECUP="$(head -1 "${E2E_ETAT_2FA:-$E2E_TMP}/a.json.recuperation" 2>/dev/null || true)"
# Un code de récupération ne sert qu'une fois : on le retire de l'état gardé (passages suivants).
[ -z "$RECUP" ] || sed -i 1d "${E2E_ETAT_2FA:-$E2E_TMP}/a.json.recuperation"
if [ -n "$RECUP" ]; then
  assert "code de récupération → 200" 200 "$(code -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" "${ORIGINE[@]}" -b "$J2" -c "$J2" -d "{\"code\":\"$RECUP\"}")"
  assert "la session partielle consommée ne sert plus → 401" 401 "$(code -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" "${ORIGINE[@]}" -b "$J2" -d "{\"code\":\"$RECUP\"}")"
  rm -f "$J2"
  assert "A : POST /api/login → 200" 200 "$(connexion "$A_EMAIL" "$A_PASS" "$f" login -c "$J2")"
  assert "@negative le même code de récupération, rejoué → 401" 401 "$(code -X POST "$BASE/api/auth/second-factor/verify" "${JSON[@]}" "${ORIGINE[@]}" -b "$J2" -d "{\"code\":\"$RECUP\"}")"
fi
rm -f "$J2"

echo "▶ parcours de référence et cloisonnement — session"
A=(-b "$JA" "${ORIGINE[@]}"); B=(-b "$JB" "${ORIGINE[@]}")
e2e_parcours A B
assert "SEC-K10 A : POST avec sa session mais sans origine → 403 (CSRF)" 403 "$(code -X POST "$BASE/api/todos" -b "$JA" "${JSON[@]}" -d '{"title":"csrf"}')"
assert "A : DELETE avec sa session, origine étrangère → 403 (CSRF)" 403 "$(code -X DELETE "$BASE/api/todos/x" -b "$JA" -H 'Origin: https://pirate.exemple')"

echo "▶ SEC-K35 jeton porteur : depuis une session récente seulement, jamais sur le seul mot de passe"
assert "@negative POST /api/tokens avec identifiants, sans session → 401" 401 "$(identifiants "$A_EMAIL" "$A_PASS" | code -X POST "$BASE/api/tokens" "${JSON[@]}" "${ORIGINE[@]}" --data-binary @-)"
assert "SEC-K10 POST /api/tokens avec la session, sans origine → 403 (CSRF)" 403 "$(code -X POST "$BASE/api/tokens" -b "$JA")"
assert "A : POST /api/tokens depuis sa session → 201" 201 "$(corps "$f" -X POST "$BASE/api/tokens" -b "$JA" "${ORIGINE[@]}")"
TA="$(champ token < "$f")"; printf 'Authorization: Bearer %s' "$TA" > "$E2E_TMP/a.hdr"
assert "B : POST /api/tokens depuis sa session → 201" 201 "$(corps "$f" -X POST "$BASE/api/tokens" -b "$JB" "${ORIGINE[@]}")"
TB="$(champ token < "$f")"; printf 'Authorization: Bearer %s' "$TB" > "$E2E_TMP/b.hdr"
assert "@negative un jeton porteur n'en fabrique pas d'autre → 401" 401 "$(code -X POST "$BASE/api/tokens" -H "@$E2E_TMP/a.hdr")"
curl -s -o /dev/null -D "$f" "$BASE/api/todos" -H "@$E2E_TMP/a.hdr"
if grep -qi '^set-cookie:' "$f"; then ko "SEC-K04 un client à jeton reçoit un cookie de session"; else ok "SEC-K04 un client à jeton ne reçoit aucun cookie de session"; fi
assert "SEC-K02 jeton altéré → 401" 401 "$(code "$BASE/api/todos" -H "Authorization: Bearer kit_$(openssl rand -hex 16)")"

if e2e_complet; then
# Le délai ne doit pas dire si un compte existe : compte inconnu et mauvais mot de passe coûtent le
# même hachage (leurre). Trois essais ratés de chaque côté, on compare les plus courts.
T_CONNU="$(e2e_temps_connexion "$B_EMAIL")"; T_INCONNU="$(e2e_temps_connexion "inconnu-$RANDOM-$(date +%s)@exemple.test")"
if [ "$((T_INCONNU * 2))" -ge "$T_CONNU" ]; then
  ok "SEC-K05 délai d'un refus : compte inconnu ${T_INCONNU} ms, mauvais mot de passe ${T_CONNU} ms (même ordre de grandeur)"
else
  ko "délai d'un refus : compte inconnu ${T_INCONNU} ms contre ${T_CONNU} ms pour un mauvais mot de passe — le délai trahit l'existence du compte"
fi
fi

echo "▶ parcours de référence et cloisonnement — jeton porteur (sans en-tête Origin)"
A=(-H "@$E2E_TMP/a.hdr"); B=(-H "@$E2E_TMP/b.hdr")
e2e_parcours A B

# En mode distant, le compte à effacer vient de l'appelant (E2E_C_EMAIL, E2E_C_PASSWORD), créé sur la
# cible : le harnais n'a pas accès à sa base. Sans lui, le bloc est dit non joué, jamais tu.
if e2e_complet && [ "$E2E_REMOTE" = 1 ] && [ -z "${E2E_C_EMAIL:-}" ]; then
  echo "  · SEC-K46 effacement par l'API : NON JOUÉ (mode distant sans compte jetable E2E_C_EMAIL)"
elif e2e_complet; then
echo "▶ SEC-K46 droit à l'effacement par l'API : depuis la session, phrase recopiée, jamais par jeton"
JC="$E2E_TMP/c.jar"
if [ "$E2E_REMOTE" = 1 ]; then
  C_EMAIL="$E2E_C_EMAIL"; C_PASS="${E2E_C_PASSWORD:?E2E_C_PASSWORD manquant}"
else
  C_EMAIL="efface-$RANDOM-$(date +%s)@exemple.test"; C_PASS="mdp-efface-$(openssl rand -hex 12)"
  printf '%s\n' "$C_PASS" | kit_php php bin/account.php create "$C_EMAIL" >/dev/null 2>&1 || ko "création du compte à effacer"
fi
e2e_session C "$C_EMAIL" "$C_PASS" "$JC"
EFF='{"confirmation":"effacer mon compte"}'
assert "C : une tâche créée → 201" 201 "$(code -X POST "$BASE/api/todos" "${JSON[@]}" "${ORIGINE[@]}" -b "$JC" -d '{"title":"à effacer"}')"
assert "C : POST /api/tokens depuis sa session → 201" 201 "$(corps "$f" -X POST "$BASE/api/tokens" -b "$JC" "${ORIGINE[@]}")"
TC="$(champ token < "$f")"
assert "@negative SEC-K46 DELETE /api/me par jeton porteur → 403 (un jeton volé n'efface pas un compte)" 403 "$(printf '%s' "$EFF" | code -X DELETE "$BASE/api/me" "${JSON[@]}" -H "Authorization: Bearer $TC" --data-binary @-)"
assert "@negative SEC-K10 DELETE /api/me avec la session, sans origine → 403 (CSRF)" 403 "$(printf '%s' "$EFF" | code -X DELETE "$BASE/api/me" "${JSON[@]}" -b "$JC" --data-binary @-)"
assert "@negative SEC-K46 DELETE /api/me, phrase absente ou fausse → 400" 400 "$(code -X DELETE "$BASE/api/me" "${JSON[@]}" "${ORIGINE[@]}" -b "$JC" -d '{"confirmation":"oui"}')"
assert "@negative SEC-K46 DELETE /api/me, champ inconnu → 400" 400 "$(code -X DELETE "$BASE/api/me" "${JSON[@]}" "${ORIGINE[@]}" -b "$JC" -d '{"confirmation":"effacer mon compte","id":"autre"}')"
assert "@security SEC-K46 DELETE /api/me depuis la session, phrase recopiée → 200" 200 "$(printf '%s' "$EFF" | corps "$f" -X DELETE "$BASE/api/me" "${JSON[@]}" "${ORIGINE[@]}" -b "$JC" -c "$JC" --data-binary @- -D "$f.h")"
verifier "SEC-K46 réponse {\"erased\":true}" grep -q '"erased":true' "$f"
verifier "SEC-K46 cookie de session retiré" grep -qiE '^set-cookie: kit_session=(deleted|;)' "$f.h"
assert "SEC-K46 après effacement, la session ne vaut plus rien → 401" 401 "$(code "$BASE/api/me" -b "$JC")"
assert "SEC-K46 après effacement, le jeton émis ne vaut plus rien → 401" 401 "$(code "$BASE/api/todos" -H "Authorization: Bearer $TC")"
assert "SEC-K46 après effacement, le mot de passe ne connecte plus → 401" 401 "$(identifiants "$C_EMAIL" "$C_PASS" | code -X POST "$BASE/api/login" "${JSON[@]}" "${ORIGINE[@]}" --data-binary @-)"
fi

echo "▶ documentation OpenAPI produite par API Platform"
assert "GET /api/docs.jsonopenapi sans identité → 401" 401 "$(code "$BASE/api/docs.jsonopenapi")"
assert "GET /api/docs.jsonopenapi → 200" 200 "$(corps "$f" "$BASE/api/docs.jsonopenapi" "${A[@]}")"
verifier "schéma de sécurité « sessionCookie » (cookie) déclaré" grep -q '"sessionCookie":{"type":"apiKey"' "$f"
verifier "schéma de sécurité « bearerToken » (http bearer) déclaré" grep -q '"bearerToken":{"type":"http"' "$f"
for chemin in $(grep -o '"/api/[^"]*"' "$ROOT/openapi/todos.openapi.json" | sort -u | tr -d '"'); do
  verifier "la documentation couvre $chemin du contrat" grep -qF "\"$(printf '%s' "$chemin" | sed 's#/#\\/#g')\":" "$f"
done

if e2e_complet; then
echo "▶ SEC-K06 SEC-K38 limitation des essais : un seul compteur par compte (variantes du courriel), verrou croissant, essais simultanés"
essai() { printf '{"email":"%s","password":"mauvais-%s"}' "$1" "$RANDOM" | code -X POST "$BASE/api/$2" "${JSON[@]}" "${ORIGINE[@]}" --data-binary @- "${@:3}"; }
jetable="jetable-$RANDOM-$(date +%s)@exemple.test"
# Cinq essais ratés sur LE MÊME compte, écrits de cinq façons (espace, tabulation, casse) : ils
# tombent dans le même compteur. /api/login est le seul point d'entrée à mot de passe.
for forme in "$jetable" " $jetable" "$jetable\\t" "${jetable^^}" "$jetable "; do
  assert "essai raté « $forme » → 401" 401 "$(essai "$forme" login)"
done
assert "6e essai, autre variante → 429" 429 "$(essai "  $jetable" login -D "$E2E_TMP/429.h")"
verifier "SEC-K06 verrou d'une minute au cinquième échec (Retry-After de 55 à 60 s)" grep -qiE '^retry-after: *(5[5-9]|60)\b' "$E2E_TMP/429.h"
assert "… et sous sa forme exacte aussi → 429" 429 "$(essai "$jetable" login)"
# Accents : la base compare sans accent par défaut. « é » pour « e » ne doit PAS désigner le compte de A.
accentue="$(printf '%s' "$A_EMAIL" | sed 's/e/é/; t; s/a/á/')"
if [ "$accentue" != "$A_EMAIL" ]; then
  assert "variante accentuée du courriel de A, avec le bon mot de passe → 401" 401 "$(identifiants "$accentue" "$A_PASS" | code -X POST "$BASE/api/login" "${JSON[@]}" "${ORIGINE[@]}" --data-binary @-)"
fi
# Douze essais ratés LANCÉS EN MÊME TEMPS sur un compte : au plus cinq mots de passe sont vérifiés.
simultane="simultane-$RANDOM-$(date +%s)@exemple.test"
for i in $(seq 1 12); do ( essai "$simultane" login > "$E2E_TMP/simultane.$i" ) & done
wait
verifies="$(cat "$E2E_TMP"/simultane.* | grep -o 401 | wc -l | tr -d ' ')"; refuses="$(cat "$E2E_TMP"/simultane.* | grep -o 429 | wc -l | tr -d ' ')"
if [ "$verifies" -le 5 ] && [ "$((verifies + refuses))" = 12 ]; then
  ok "12 essais simultanés : $verifies vérifiés (401), $refuses refusés d'emblée (429)"
else
  ko "12 essais simultanés : $verifies vérifiés (401), $refuses refusés (429) — attendu au plus 5 vérifiés"
fi
fi

echo "▶ SEC-K03 révocation et déconnexion (le smoke défait ce qu'il a fait)"
assert "A : DELETE /api/tokens/current → 204" 204 "$(code -X DELETE "$BASE/api/tokens/current" -H "@$E2E_TMP/a.hdr")"
assert "A : jeton révoqué → 401" 401 "$(code "$BASE/api/todos" -H "@$E2E_TMP/a.hdr")"
assert "B : DELETE /api/tokens/current → 204" 204 "$(code -X DELETE "$BASE/api/tokens/current" -H "@$E2E_TMP/b.hdr")"
assert "A : POST /api/logout → 204" 204 "$(code -X POST "$BASE/api/logout" -b "$JA" "${ORIGINE[@]}")"
assert "A : session fermée → 401" 401 "$(code "$BASE/api/me" -b "$JA")"
assert "B : POST /api/logout → 204" 204 "$(code -X POST "$BASE/api/logout" -b "$JB" "${ORIGINE[@]}")"

if [ "$E2E_REMOTE" = 0 ]; then
  echo "▶ SEC-K28 inscription limitée par adresse (10 par 10 minutes)"
  dernier=""
  for i in $(seq 1 11); do dernier="$(connexion "flot-$i-$RANDOM@exemple.test" "un-mot-de-passe-long-$i" "$f" register)"; done
  assert "inscriptions en rafale depuis une adresse → 429" 429 "$dernier"

  echo "▶ SEC-K24 expiration des sessions côté application (inactivité ramenée à 2 s pour l'essai)"
  kit_serve apiplatform "$PERSISTENCE" -e KIT_SESSION_IDLE=2
  rm -f "$JA"; e2e_session a "$A_EMAIL" "$A_PASS" "$JA"
  assert "A : session fraîche → 200" 200 "$(code "$BASE/api/me" -b "$JA")"
  sleep 3
  assert "A : session inactive depuis plus longtemps que la limite → 401" 401 "$(code "$BASE/api/me" -b "$JA")"
  assert "A : la session expirée ne revit pas → 401" 401 "$(code "$BASE/api/me" -b "$JA")"

  echo "▶ SEC-K36 SEC-K48 facteur perdu : php bin/account.php reset-second-factor révoque sessions et jetons, puis réenrôlement"
  kit_serve apiplatform "$PERSISTENCE"
  rm -f "$JA"; e2e_session a "$A_EMAIL" "$A_PASS" "$JA"
  assert "A : POST /api/tokens depuis une session fraîche → 201" 201 "$(corps "$f" -X POST "$BASE/api/tokens" -b "$JA" "${ORIGINE[@]}")"
  printf 'Authorization: Bearer %s' "$(champ token < "$f")" > "$E2E_TMP/a.hdr"
  rm -f "$JB"; e2e_session b "$B_EMAIL" "$B_PASS" "$JB"
  assert "avant la remise à zéro : session de A → 200" 200 "$(code "$BASE/api/me" -b "$JA")"
  assert "avant la remise à zéro : jeton de A → 200" 200 "$(code "$BASE/api/todos" -H "@$E2E_TMP/a.hdr")"
  if kit_php php bin/account.php reset-second-factor "$A_EMAIL" 2>/dev/null | grep -q 'remis à zéro'; then ok "outil : second facteur de A remis à zéro"; else ko "outil : reset-second-factor"; fi
  assert "SEC-K48 la session de A ouverte avant la remise à zéro est révoquée → 401" 401 "$(code "$BASE/api/me" -b "$JA")"
  assert "SEC-K48 le jeton de A émis avant la remise à zéro est révoqué → 401" 401 "$(code "$BASE/api/todos" -H "@$E2E_TMP/a.hdr")"
  assert "@negative la session de B n'est pas touchée → 200" 200 "$(code "$BASE/api/me" -b "$JB")"
  assert "A : POST /api/login → 200" 200 "$(connexion "$A_EMAIL" "$A_PASS" "$f" login)"
  verifier "A, facteur remis à zéro : étape rendue « enrolement »" grep -qF '"step":"enrolement"' "$f"
  echo "▶ @security SEC-K01 SEC-K02 — mots de passe et jetons jamais en clair (base, journaux)"
  e2e_fuites "$ROOT" "$A_PASS" "$B_PASS" "$TA" "$TB"
  echo "▶ @security SEC-K13 — base injoignable"
  e2e_base_injoignable apiplatform "$PERSISTENCE"
fi

e2e_fin "e2e (API Platform)"
