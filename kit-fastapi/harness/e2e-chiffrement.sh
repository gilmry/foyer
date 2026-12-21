#!/usr/bin/env bash
# Gate `chiffrement` (ADR-005, protection par personne) : le port Chiffreur contre uvicorn réel,
# PostgreSQL (base métier ET coffre de clés, deux bases) et OpenBao en mode dev.
#
#   @happy     clair, local, openbao, openbao-cache : un todo écrit se relit ;
#   @security  rien en clair dans la base métier (titre, courriel et son index aveugle) hors de la
#              variante clair (son témoin), une clé par
#              personne, rangée enveloppée dans le coffre (60 octets en local, `vault:v1:` par transit) ;
#   @negative  OpenBao arrêté : 503, aucun titre dans la réponse ;
#   @edge      openbao-cache : OpenBao arrêté, la lecture passe pendant le TTL (aucun appel), puis 503.
# Aucun secret en argument : identifiants par fichier, clés tirées à chaque exécution.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image; ensure_postgres; ensure_openbao
PORT="${KIT_CHIFFREMENT_PORT:-18083}"
BASE="http://127.0.0.1:$PORT"
TTL=4
T="$(mktemp -d)"; chmod 700 "$T"
cid=""
arreter() { [ -n "$cid" ] && docker stop "$cid" >/dev/null 2>&1 || true; cid=""; }
trap 'arreter; arreter_openbao; rm -rf "$T"' EXIT

reset_schema; reset_cles
kit_py python -m app.migrate up >/dev/null
docker run --rm --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app "${CLES_ENV[@]}" \
  todo-kit-fastapi:local python -m app.migrate --cles up >/dev/null

demarrer() {  # $1 = variante
  local protection=par-personne env=production mfa=()
  # Sous par-personne, aucune clé d'instance du second facteur : le secret passe par le Chiffreur.
  [ "$1" = clair ] && protection=clair && mfa=(-e TODO_MFA_KEY="$(kit_alea 32)")
  [ "$1" = local ] && env=development
  arreter
  cid=$(docker run -d --rm --network host -v "$ROOT":/app:ro -w /app -e PYTHONPATH=/app "${DB_ENV[@]}" \
    "${CLES_ENV[@]}" "${OPENBAO_ENV[@]}" -e TODO_ENV="$env" \
    -e TODO_SECRET_KEY="$(kit_alea 32)" "${mfa[@]}" -e TODO_REGISTRATION=open \
    -e TODO_PUBLIC_URL="$BASE" -e TODO_PROTECTION="$protection" -e CHIFFREMENT="$1" \
    -e CHIFFREMENT_CLE_LOCALE="$(kit_alea 32)" -e CHIFFREMENT_CACHE_TTL_S=$TTL \
    todo-kit-fastapi:local uvicorn app.http.app:app --host 127.0.0.1 --port "$PORT" --log-level warning)
  local i
  for i in $(seq 1 60); do curl -sf "$BASE/api/health" >/dev/null 2>&1 && return 0; sleep 0.5; done
  echo "  ✗ serveur $1 injoignable"; docker logs "$cid" 2>&1 | tail -5; return 1
}

fail=0
assert() { if [ "$2" = "$3" ]; then echo "  ✓ $1"; else echo "  ✗ $1 : attendu « $2 », obtenu « $3 »"; fail=1; fi; }
champ() { printf '%s' "$2" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }
alea() { head -c "${1:-8}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

# Un compte neuf, sa session complète (mot de passe puis second facteur) dans $T/$1.session.
compte() {
  printf '{"email":"%s-%s@exemple.invalid","password":"%s"}' "$1" "$(alea 4)" "$(alea 18)" > "$T/$1.json"
  curl -s -o /dev/null -X POST "$BASE/api/auth/register" -H 'Content-Type: application/json' --data-binary "@$T/$1.json"
  python3 -I "$ROOT/harness/connexion.py" session "$BASE" "$T/$1.json" > "$T/$1.session"
}
ecrire() {  # $1 compte, $2 titre → identifiant du todo
  champ id "$(curl -s -H "@$T/$1.session" -H "Origin: $BASE" -H 'Content-Type: application/json' \
    -X POST "$BASE/api/todos" -d "{\"title\":\"$2\"}")"
}
lire() { curl -s -w '\n%{http_code}' -H "@$T/$1.session" "$BASE/api/todos"; }
proprietaire() { champ id "$(curl -s -H "@$T/$1.session" "$BASE/api/auth/me")"; }
# Le titre tel que la base métier le range, lu par le login applicatif sous la politique de ligne.
stocke() {  # $1 propriétaire, $2 todo
  docker exec todo-postgres psql -U "$KIT_DB" -d "$KIT_DB" -tA \
    -c "SELECT set_config('todo.owner_id', '$1', false) IS NULL" -c "SELECT title FROM todos WHERE id = '$2'" | tail -n1
}

for variante in clair local openbao openbao-cache; do
  echo "[$variante]"
  demarrer "$variante"
  titre="rendez-vous-$(alea 6)"
  compte "$variante"
  id=$(ecrire "$variante" "$titre")
  reponse=$(lire "$variante")
  assert "@happy relit le titre" 1 "$(printf '%s' "$reponse" | grep -c "$titre" || true)"
  qui=$(proprietaire "$variante")
  brut=$(stocke "$qui" "$id")
  cles=$(cles_sql "SELECT count(*) FROM cles_personnes WHERE personne_id = '$qui'")
  courriel=$(kit_sql "SELECT email || ' ' || email_index FROM accounts WHERE id = '$qui'")
  totp=$(kit_sql "SELECT left(key_id, 3) FROM second_factors WHERE account_id = '$qui' AND active")
  case "$variante" in
    clair)
      assert "@security témoin : la variante clair range le titre en clair" "$titre" "$brut"
      assert "@security aucune clé sans protection" 0 "$cles"
      assert "@security témoin : courriel clair, index = courriel" 2 "$(printf '%s' "$courriel" | grep -o '@exemple.invalid' | wc -l | tr -d ' ')"
      assert "@security témoin : secret TOTP sous la clé d'instance" k "${totp:0:1}" ;;
    *)
      assert "@security titre absent de la base métier" 0 "$(printf '%s' "$brut" | grep -c "$titre" || true)"
      assert "@security titre rangé chiffré (pp1:)" pp1 "${brut:0:3}"
      assert "@security une clé pour la personne" 1 "$cles"
      assert "@security courriel absent de la base métier (chiffré, index aveugle)" "0 pp1 vault:v1:" \
        "$(printf '%s' "$courriel" | grep -c '@' || true) ${courriel:0:3} $(printf '%s' "$courriel" | cut -d' ' -f2 | cut -c1-9)"
      assert "@security secret TOTP scellé sous la clé de la personne" "pp:" "$totp"
      if [ "$variante" = local ]; then
        assert "@security clé enveloppée (nonce, clé, étiquette : 60 octets)" 60 \
          "$(cles_sql "SELECT length(cle_enveloppee) FROM cles_personnes WHERE personne_id = '$qui'")"
      else
        assert "@security clé enveloppée par transit" t \
          "$(cles_sql "SELECT convert_from(cle_enveloppee,'UTF8') LIKE 'vault:v1:%' FROM cles_personnes WHERE personne_id = '$qui'")"
      fi ;;
  esac
  if [ "$variante" = openbao ]; then
    echo "[@negative OpenBao arrêté]"
    arreter_openbao
    reponse=$(lire openbao)
    assert "@negative relecture → 503" 503 "$(printf '%s' "$reponse" | tail -n1)"
    assert "@negative aucun titre renvoyé" 0 "$(printf '%s' "$reponse" | grep -c "$titre" || true)"
    assert "@negative écriture → 503" 503 "$(curl -s -o /dev/null -w '%{http_code}' -H "@$T/openbao.session" \
      -H "Origin: $BASE" -H 'Content-Type: application/json' -X POST "$BASE/api/todos" -d '{"title":"x"}')"
    ensure_openbao  # mode dev : une nouvelle clé maîtresse, les clés précédentes ne s'ouvrent plus
  fi
done

echo "[@edge cache de ${TTL} s, OpenBao arrêté]"
# Le serveur openbao-cache tourne encore ; l'écriture a mis la clé de la personne en cache.
arreter_openbao
reponse=$(lire openbao-cache)
assert "@edge pendant le TTL : lecture servie sans OpenBao" 200 "$(printf '%s' "$reponse" | tail -n1)"
sleep $((TTL + 1))
reponse=$(lire openbao-cache)
assert "@edge après le TTL : 503" 503 "$(printf '%s' "$reponse" | tail -n1)"
assert "@edge après le TTL : aucun titre" 0 "$(printf '%s' "$reponse" | grep -c 'rendez-vous' || true)"

echo ""
if [ "$fail" = 0 ]; then echo "chiffrement: 🟢 protection par personne prouvée sur les quatre variantes"; else echo "chiffrement: 🔴"; fi
exit "$fail"
