#!/usr/bin/env bash
# Gate `maquette` : la maquette cliquable de l'atelier (front seul, API simulée depuis le contrat)
# démarre et ne peut montrer que ce que le contrat offre. Léger : ni base, ni back, ni compilation.
# Joué sur une COPIE jetable du kit, sous un projet compose à lui, détruit à la fin, volumes compris.
#
# Prouve :
#   0. chaque réponse de succès du contrat porte son exemple (`harness/exemples_contrat.py`) ;
#      témoin : le même contrat privé de ses exemples est refusé ;
#   1. ni base ni back ne tournent ; la page de pilotage annonce le mode maquette, voyant vert ;
#   2. l'îlot est servi par Vite, et /api est l'API simulée : les réponses sont les exemples du
#      contrat (openapi/todos.openapi.json) ;
#   3. la session de maquette du relais, en deux temps : refus avant connexion, connexion, refus
#      avant le code, code, données, déconnexion ;
#   4. hors contrat, rien : un chemin absent du contrat répond 404, un corps invalide reçoit l'erreur que le contrat déclare (422) ;
#   5. une sauvegarde dans l'îlot est servie sans redémarrage ;
#   6. toucher le contrat fait passer le voyant à « arbitrage » ; revenu en l'état, vert.
# Ne prouve pas : l'agent lui-même, ni la persistance (l'API simulée est sans état, par construction).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJET="maquette-gate-$$"
PORT_PILOTAGE="${MAQUETTE_GATE_PORT:-23101}"
PORT_APP="${MAQUETTE_GATE_PORT_APP:-24422}"
COPIE="$(mktemp -d)"

export TTYD_USER=gate TTYD_PASS="gate-$$" ATELIER_PORT="$PORT_PILOTAGE" ATELIER_PORT_APP="$PORT_APP" AGENT_HARNAIS=shell
export COMPOSE_PROFILES=maquette ATELIER_MODE=maquette ATELIER_API=http://simulation:4010
dc() { docker compose -p "$PROJET" -f "$COPIE/atelier/compose.yml" "$@"; }

fin() {
  local code=$?
  if [ "$code" != 0 ]; then echo "--- derniers journaux ---"; dc logs --tail 30 2>/dev/null || true; fi
  COMPOSE_PROFILES=complet,maquette dc down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$COPIE"
  exit "$code"
}
trap fin EXIT
echec() { echo "maquette: 🔴 $*"; exit 1; }
attendre() {  # secondes, description, commande…
  local n="$1" quoi="$2"; shift 2
  for _ in $(seq 1 "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done
  echec "$quoi (après ${n} s)"
}

( cd "$ROOT" && git ls-files -co --exclude-standard -z | xargs -0 cp --parents -t "$COPIE" )
mkdir -p "$COPIE/atelier/etat"

# 0. La maquette ne sert que les exemples écrits en conception : une réponse nue est refusée.
python3 -I "$ROOT/harness/exemples_contrat.py" "$COPIE/openapi/todos.openapi.json" || echec "une réponse du contrat n'a pas d'exemple"
python3 -I - "$COPIE/openapi/todos.openapi.json" "$COPIE/nu.openapi.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1], encoding="utf-8"))
for s in c.get("components", {}).get("schemas", {}).values():
    s.pop("example", None); s.pop("examples", None)
for ops in c["paths"].values():
    for op in ops.values():
        for r in op.get("responses", {}).values():
            for m in (r.get("content") or {}).values():
                m.pop("example", None); m.pop("examples", None)
json.dump(c, open(sys.argv[2], "w", encoding="utf-8"))
PY
python3 -I "$ROOT/harness/exemples_contrat.py" "$COPIE/nu.openapi.json" >/dev/null && echec "témoin : un contrat sans exemple est accepté"
rm -f "$COPIE/nu.openapi.json"
echo "  ✓ chaque réponse de succès a son exemple ; témoin : un contrat sans exemple est refusé"

echo "▶ démarrage ($PROJET, pilotage :$PORT_PILOTAGE, application :$PORT_APP)"
dc up --build -d --quiet-pull >"$COPIE/demarrage.log" 2>&1 || { tail -20 "$COPIE/demarrage.log"; echec "la composition ne démarre pas"; }

P="http://127.0.0.1:$PORT_PILOTAGE"
A="http://127.0.0.1:$PORT_APP"
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
voyant() { curl -sf "$P/etat/architecture.json" 2>/dev/null || true; }
statut() { voyant | grep -E "\"statut\": ?\"$1\"" >/dev/null; }   # JSON compact ou non

# 1. Ni base ni back ; mode annoncé.
services="$(dc ps --services 2>/dev/null)"
grep -qx back <<<"$services" && echec "le back tourne en mode maquette"
grep -qx base <<<"$services" && echec "la base tourne en mode maquette"
grep -qx simulation <<<"$services" || echec "l'API simulée ne tourne pas"
attendre 120 "page de pilotage injoignable" curl -sf "$P/"
curl -sf "$P/" | grep 'id="mode"' >/dev/null || echec "la page n'affiche pas le mode"
attendre 60 "voyant pas vert au départ" statut vert
voyant | grep -E '"mode": ?"maquette"' >/dev/null || echec "le voyant n'annonce pas le mode maquette"
echo "  ✓ ni base ni back ; page et voyant en mode maquette, vert"

# 2. L'îlot par Vite, /api simulée depuis le contrat.
attendre 180 "Vite ne sert pas l'application" curl -sf "$A/"
curl -sf "$A/" | grep 'id="todoSection"' >/dev/null || echec "la page de l'îlot n'est pas servie"
attendre 60 "l'API simulée ne répond pas par Vite" curl -sf "$A/api/health"
curl -sf "$A/api/health" | grep '"status":"ok"' >/dev/null || echec "/api/health ne rend pas l'exemple du contrat"
echo "  ✓ îlot par Vite ; /api rend les exemples du contrat"

# 3. Session de maquette, en deux temps (ADR-003) : la connexion n'ouvre que le second facteur.
[ "$(code "$A/api/todos")" = 401 ] || echec "/api/todos accepté avant connexion"
[ "$(code "$A/api/auth/me")" = 401 ] || echec "/api/auth/me accepté avant connexion"
J='Content-Type: application/json'
[ "$(code -X POST -H "$J" -d '{"code":"123456"}' "$A/api/auth/second-factor/verify")" = 401 ] \
  || echec "le second facteur accepté avant connexion"
[ "$(code -X POST -H "$J" -d '{"email":"camille@exemple.invalid","password":"maquette-fictive"}' "$A/api/auth/login")" = 200 ] \
  || echec "la connexion de maquette échoue"
[ "$(code "$A/api/todos")" = 401 ] || echec "/api/todos accepté avant le code du second facteur"
[ "$(code -X POST -H "$J" -d '{"code":"123456"}' "$A/api/auth/second-factor/verify")" = 200 ] \
  || echec "le code de maquette est refusé"
curl -sf "$A/api/todos" | grep "Relire la proposition" >/dev/null || echec "/api/todos ne rend pas l'exemple après connexion"
curl -sf "$A/api/auth/me" | grep "camille@exemple.invalid" >/dev/null || echec "/api/auth/me ne rend pas l'exemple après connexion"
echo "  ✓ session de maquette : refus, connexion, refus avant le code, code, exemples du contrat"

# 4. Hors contrat.
[ "$(code "$A/api/factures")" = 404 ] || echec "un chemin absent du contrat ne répond pas 404"
[ "$(code -X POST -H "$J" -d '{"titre":1}' "$A/api/todos")" = 422 ] || echec "un corps hors contrat ne reçoit pas l'erreur déclarée par le contrat (422)"
code -X POST "$A/api/auth/logout" >/dev/null
[ "$(code "$A/api/todos")" = 401 ] || echec "la déconnexion ne ferme pas la session de maquette"
echo "  ✓ hors contrat : 404 sur un chemin absent, 422 déclaré sur un corps invalide ; déconnexion"

# 5. Front : une sauvegarde est servie.
MARQUE="marque-maquette-$$"
printf '\n<p hidden>%s</p>\n' "$MARQUE" >> "$COPIE/frontend-todos/src/Todos.svelte"
module_marque() { curl -sf "$A/src/Todos.svelte?t=$(date +%s%N)" | grep "$MARQUE" >/dev/null; }
attendre 30 "Vite ne sert pas la modification de l'îlot" module_marque
echo "  ✓ front : la modification de l'îlot est servie"

# 6. Le contrat est hors du périmètre de la maquette.
CONTRAT="$COPIE/openapi/todos.openapi.json"
cp "$CONTRAT" "$COPIE/contrat.orig"
printf '\n' >> "$CONTRAT"
attendre 30 "voyant pas en arbitrage quand la maquette touche le contrat" statut arbitrage
cp "$COPIE/contrat.orig" "$CONTRAT"
attendre 30 "voyant pas revenu au vert" statut vert
echo "  ✓ voyant : arbitrage quand la maquette touche le contrat, vert en l'état"

echo "maquette: 🟢 la maquette cliquable démarre sans back et ne montre que ce que le contrat offre."
