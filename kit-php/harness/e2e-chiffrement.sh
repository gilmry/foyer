#!/usr/bin/env bash
# Gate `chiffrement` (foyer#28, foyer#59) — le port Chiffreur contre le kit servi (adaptateur
# vanilla, jeton porteur), MySQL (base métier ET coffre de clés séparé) et OpenBao en mode dev, dans
# les trois variantes du kit : `clair`, `local`, `openbao` (ADR-002 du kit ; pas d'`openbao-cache` :
# PHP ne garde rien entre deux requêtes, point 3).
#   @happy    chaque variante relit le libellé écrit ;
#   @security en base, aucun libellé en clair hors de `clair` ; le coffre ne tient que des clés
#             enveloppées (`local:` ou `vault:v1:`) ; une clé par personne ;
#   @edge     une liste de N tâches ne désenveloppe qu'UNE clé (journal d'audit d'OpenBao) ;
#   @negative OpenBao arrêté → 503 sans aucun libellé ; instance repassée en `clair` → 503.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_php_image; ensure_vendor; ensure_mysql; ensure_cles_db; ensure_openbao
BASE=http://127.0.0.1:8080
T="$(mktemp -d)"
trap 'kit_stop; docker stop "$OPENBAO_CONTENEUR" >/dev/null 2>&1 || true; rm -rf "$T"' EXIT

fail=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; fail=1; }
assert() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 : attendu « $2 », obtenu « $3 »"; fi; }
sql() { docker exec todo-mysql mysql -uroot -proot -N -B -e "$1" 2>/dev/null; }
# Journal d'audit d'OpenBao (harness/openbao/audit.hcl) : chaque requête au transit y est écrite,
# ses valeurs hachées.
decrypts() { docker exec "$OPENBAO_CONTENEUR" sh -c 'grep -c "\"type\":\"request\".*\"path\":\"transit/decrypt/kit-php\"" /tmp/audit.log || true'; }

OB=(-e OPENBAO_ADDR="http://127.0.0.1:$OPENBAO_PORT" -e OPENBAO_JETON="$OPENBAO_JETON_DEV")

TITRE="appeler le notaire $RANDOM"
demarrer() { # $1 = variante, $2 = adaptateur HTTP, $3 = persistance ; écrit $T/a.hdr et $T/b.hdr
  local v="$1" http="${2:-vanilla}" pers="${3:-cqrs}" env=(--env-file "$(kit_cles_env_file)")
  case "$v" in
    clair) env+=(-e TODO_PROTECTION=clair) ;;
    local) env+=(-e TODO_PROTECTION=par-personne -e CHIFFREMENT=local) ;;
    openbao) env+=(-e TODO_PROTECTION=par-personne -e CHIFFREMENT=openbao "${OB[@]}") ;;
  esac
  kit_reset_db >/dev/null; kit_reset_cles_db >/dev/null
  ENV_COURANT="${env[*]}"
  kit_serve "$http" "$pers" "${env[@]}"
  local p; p="$(openssl rand -hex 16)"
  # L'outil des comptes tourne dans la même variante que l'instance : le courriel y est protégé.
  for qui in a b; do
    printf '%s\n' "$p" | KIT_RUN_ENV="${env[*]}" kit_php php bin/account.php create "$qui@exemple.test" >/dev/null
    printf 'Authorization: Bearer %s' "$(KIT_RUN_ENV="${env[*]}" kit_php php bin/account.php token "$qui@exemple.test" 2>/dev/null)" > "$T/$qui.hdr"
  done
}
creer() { # $1 = qui, $2 = libellé ; rend l'identifiant
  curl -s -X POST "$BASE/api/todos" -H "@$T/$1.hdr" -H 'Content-Type: application/json' \
    --data-binary "{\"title\":\"$2\"}" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p'
}

# Les deux adaptateurs HTTP et les deux persistances servent les nouveaux standards.
echo "[par-personne sur les quatre combinaisons]"
for combi in "vanilla cqrs" "vanilla doctrine" "apiplatform cqrs" "apiplatform doctrine"; do
  # shellcheck disable=SC2086
  demarrer local $combi
  id="$(creer a "$TITRE")"
  relu="$(curl -s "$BASE/api/todos/$id" -H "@$T/a.hdr" | sed -n 's/.*"title":"\([^"]*\)".*/\1/p')"
  brut="$(sql "SELECT title FROM todo.todos_lignes WHERE id = '$id'")"
  assert "@happy $combi : relu en clair, stocké pp1:" "$TITRE pp1" "$relu ${brut%%:*}"
  assert "@security SEC-K30 $combi : B ne lit pas la tâche de A" 404 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/todos/$id" -H "@$T/b.hdr")"
done

for variante in clair local openbao; do
  echo "[$variante]"
  demarrer "$variante"
  id="$(creer a "$TITRE")"
  creer b "titre de b" >/dev/null
  relu="$(curl -s "$BASE/api/todos/$id" -H "@$T/a.hdr")"
  assert "@happy relit le libellé" "$TITRE" "$(printf '%s' "$relu" | sed -n 's/.*"title":"\([^"]*\)".*/\1/p')"
  brut="$(sql "SELECT title FROM todo.todos_lignes WHERE id = '$id'")"
  cles="$(sql "SELECT count(*) FROM todo_cles.cles_personnes")"
  case "$variante" in
    clair)
      assert "@security témoin : la variante clair stocke bien du clair" "$TITRE" "$brut"
      assert "@security témoin : aucun coffre touché" 0 "$cles"
      assert "@security témoin SEC-K49 : en clair, le courriel est son propre index" 2 "$(sql "SELECT count(*) FROM todo.accounts WHERE email = email_index AND email LIKE '%@exemple.test'")" ;;
    *)
      if grep -qF "$TITRE" <<<"$brut"; then ko "@security SEC-K40 aucun libellé en clair en base"; else ok "@security SEC-K40 aucun libellé en clair en base"; fi
      assert "@security SEC-K40 valeur protégée pp1:" pp1 "${brut%%:*}"
      assert "@security SEC-K40 une clé par personne (deux personnes)" 2 "$cles"
      prefixe=$([ "$variante" = local ] && echo 'local:' || echo 'vault:v1:')
      assert "@security SEC-K43 le coffre ne tient que des clés enveloppées ($prefixe)" 2 \
        "$(sql "SELECT count(*) FROM todo_cles.cles_personnes WHERE cle_enveloppee LIKE '$prefixe%'")"
      assert "@security SEC-K49 courriels chiffrés (pp1:) et indexés à l'aveugle (vault:v1:), aucun en clair" "2 0" \
        "$(sql "SELECT count(*) FROM todo.accounts WHERE email LIKE 'pp1:%' AND email_index LIKE 'vault:v1:%'") $(sql "SELECT count(*) FROM todo.accounts WHERE email LIKE '%@%' OR email_index LIKE '%@%'")"
      if sql "SHOW TABLES FROM todo" | grep -q cles_personnes; then ko "@security le coffre est hors de la base métier"; else ok "@security le coffre est hors de la base métier"; fi ;;
  esac
done

# @edge — openbao tourne encore : une liste de trois tâches ouvre la clé de A une seule fois.
echo "[@edge une clé ouverte une fois par requête]"
creer a "deux" >/dev/null; creer a "trois" >/dev/null
d0="$(decrypts)"
n="$(curl -s "$BASE/api/todos" -H "@$T/a.hdr" | grep -o '"id"' | wc -l | tr -d ' ')"
d1="$(decrypts)"
assert "@edge liste de 3 tâches relue" 3 "$n"
assert "@edge un seul désenveloppement pour la requête" 1 "$((d1 - d0))"
curl -s -o /dev/null "$BASE/api/todos" -H "@$T/a.hdr"
assert "@edge requête suivante : la clé se rouvre (aucun cache entre requêtes)" 1 "$(( $(decrypts) - d1 ))"

# @negative — OpenBao arrêté : 503 et aucun libellé.
echo "[@negative OpenBao arrêté]"
docker stop "$OPENBAO_CONTENEUR" >/dev/null
for chemin in "/api/todos/$id" /api/todos; do
  c="$(curl -s -o "$T/r" -w '%{http_code}' "$BASE$chemin" -H "@$T/a.hdr")"
  assert "@negative SEC-K41 GET $chemin → 503" 503 "$c"
  # Le corps est un problème RFC 9457 (son champ `title` est celui du problème) : ni libellé, ni chiffré.
  if grep -qF "$TITRE" "$T/r" || grep -q 'pp1:' "$T/r"; then ko "@negative SEC-K41 aucun libellé renvoyé"; else ok "@negative SEC-K41 aucun libellé renvoyé"; fi
done
c="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/api/todos" -H "@$T/a.hdr" -H 'Content-Type: application/json' --data-binary '{"title":"x"}')"
assert "@negative SEC-K41 écriture sans service de clés → 503 (jamais écrite en clair)" 503 "$c"
assert "@negative SEC-K41 rien d'écrit en clair" 0 "$(sql "SELECT count(*) FROM todo.todos_lignes WHERE title = 'x'")"
jeton="$(KIT_RUN_ENV="$ENV_COURANT" kit_php php bin/account.php token a@exemple.test 2>/dev/null; echo " $?")"
case "$jeton" in
  kit_*) ko "@negative SEC-K49 sans service de clés, l'index du courriel ne se replie pas sur le clair" ;;
  *" 0") ko "@negative SEC-K49 sans service de clés, l'index du courriel ne se replie pas sur le clair (code 0)" ;;
  *) ok "@negative SEC-K49 sans service de clés, le compte n'est pas retrouvé par son courriel en clair (refus)" ;;
esac

# @negative — l'instance repasse en `clair` sur des données protégées : 503, jamais le chiffré.
echo "[@negative données protégées, instance en clair]"
kit_serve vanilla cqrs --env-file "$(kit_cles_env_file)" -e TODO_PROTECTION=clair
c="$(curl -s -o "$T/r" -w '%{http_code}' "$BASE/api/todos/$id" -H "@$T/a.hdr")"
assert "@negative SEC-K41 valeur protégée lue en clair → 503" 503 "$c"
if grep -q 'pp1:' "$T/r"; then ko "@negative SEC-K41 le chiffré n'est pas servi"; else ok "@negative SEC-K41 le chiffré n'est pas servi"; fi

# @negative — configuration refusée : `local` dès qu'une adresse publique est posée.
c="$(KIT_RUN_ENV="--env-file $(kit_cles_env_file) -e TODO_PROTECTION=par-personne -e CHIFFREMENT=local -e KIT_PUBLIC_URL=https://exemple.test" \
  kit_php php bin/account.php rewrap >/dev/null 2>&1; echo $?)"
assert "@negative SEC-K45 CHIFFREMENT=local refusé hors développement" 1 "$c"

echo ""
if [ "$fail" = 0 ]; then echo "chiffrement (foyer#28, foyer#59) : 🟢"; else echo "chiffrement : 🔴"; fi
exit "$fail"
