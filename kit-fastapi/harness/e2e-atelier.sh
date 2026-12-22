#!/usr/bin/env bash
# Gate `atelier` (foyer#75) : l'atelier de retouche UX de kit-fastapi démarre et fait ce qu'il promet.
# Joué sur une COPIE jetable du kit (il modifie un fichier du front et un du back), sous un nom de
# projet compose à lui (jamais celui d'un atelier en cours), détruit à la fin, volumes compris.
#
# Prouve :
#   1. la page de pilotage répond et porte le bandeau « retouche UX : données fictives » ;
#   2. le terminal de l'agent refuse sans identifiants (401) et répond avec (200) ;
#   3. les journaux répondent, et le proxy du socket Docker refuse toute écriture ;
#   3 bis. le réseau sortant de l'agent (#74) : le fournisseur du modèle et le registre npm passent
#      par le mandataire, un domaine hors liste est refusé (403), et sans mandataire l'agent ne
#      sort pas du tout (réseau interne) ;
#   4. l'application répond par Vite, /api passe au back, et une personne s'inscrit, se connecte et
#      crée une tâche par ce relais (cookie de session et contrôle de l'origine) ;
#   5. le front : une sauvegarde dans l'îlot est servie par Vite sans redémarrage ;
#   6. le back : une sauvegarde dans app/ relance uvicorn, qui répond de nouveau ;
#   7. le voyant : vert ; rouge quand le domaine importe une bibliothèque d'infrastructure (verify)
#      ou dépend de HTTP (architecture) ; « arbitrage » quand la retouche touche le domaine ; sur le
#      chemin réel du contrat, rouge quand un schéma change sans contrat régénéré, arbitrage quand
#      le contrat est régénéré ; vert au retour à l'état d'entrée ;
#   8. l'agent ne termine pas son tour en rouge, ni hors du périmètre (hook Stop joué DANS le
#      conteneur de l'agent, code 2) ; hors atelier, le périmètre ne s'applique pas ;
#   9. rien ne se committe en rouge, ni hors du périmètre depuis l'atelier (hook pre-commit).
# Ne prouve pas : l'agent lui-même (aucun jeton de modèle dans un gate), ni la poussée HMR par
# websocket jusqu'au navigateur (on vérifie que Vite sert le module modifié).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJET="atelier-fastapi-gate-$$"
PORT_PILOTAGE="${ATELIER_GATE_PORT:-23001}"
PORT_APP="${ATELIER_GATE_PORT_APP:-24322}"
COPIE="$(mktemp -d)"
NODE_IMAGE="node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb"

export TTYD_USER=gate TTYD_PASS="gate-$$" ATELIER_PORT="$PORT_PILOTAGE" ATELIER_PORT_APP="$PORT_APP" AGENT_HARNAIS=shell
# Le mode complet, comme `atelier/lancer.sh` sans option : base et back réels (profil compose).
export COMPOSE_PROFILES=complet ATELIER_MODE=complet ATELIER_API=http://back:8080
dc() { docker compose -p "$PROJET" -f "$COPIE/atelier/compose.yml" "$@"; }

fin() {
  local code=$?
  if [ "$code" != 0 ]; then echo "--- derniers journaux ---"; dc logs --tail 30 2>/dev/null || true; echo "--- back ---"; dc logs --tail 30 back 2>/dev/null || true; fi
  COMPOSE_PROFILES=complet,maquette dc down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$COPIE"
  exit "$code"
}
trap fin EXIT
echec() { echo "atelier: 🔴 $*"; exit 1; }
attendre() {  # secondes, description, commande…
  local n="$1" quoi="$2"; shift 2
  for _ in $(seq 1 "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done
  echec "$quoi (après ${n} s)"
}

# Copie du kit tel qu'il est sur le poste (fichiers versionnés et nouveaux, sans les ignorés).
( cd "$ROOT" && git ls-files -co --exclude-standard -z | xargs -0 cp --parents -t "$COPIE" )
mkdir -p "$COPIE/atelier/etat"

echo "▶ démarrage ($PROJET, pilotage :$PORT_PILOTAGE, application :$PORT_APP)"
dc up --build -d --quiet-pull >"$COPIE/demarrage.log" 2>&1 || { tail -20 "$COPIE/demarrage.log"; echec "la composition ne démarre pas"; }

P="http://127.0.0.1:$PORT_PILOTAGE"
A="http://127.0.0.1:$PORT_APP"

# 1. Page de pilotage et bandeau.
attendre 120 "page de pilotage injoignable" curl -sf "$P/"
curl -sf "$P/" | grep "Retouche UX : données fictives uniquement" >/dev/null || echec "bandeau « retouche UX » absent"
echo "  ✓ page de pilotage et bandeau"

# 2. Terminal : identifiants exigés.
attendre 60 "terminal injoignable" curl -sf -u "$TTYD_USER:$TTYD_PASS" "$P/terminal/"
code=$(curl -s -o /dev/null -w '%{http_code}' "$P/terminal/")
[ "$code" = 401 ] || echec "terminal sans identifiants : $code au lieu de 401"
if dc logs agent 2>/dev/null | grep -i 'credential' >/dev/null; then echec "le journal de l'agent montre les identifiants du terminal"; fi
echo "  ✓ terminal : 401 sans identifiants, 200 avec ; identifiants absents du journal"

# 3. Journaux, et socket Docker en lecture seule.
attendre 60 "journaux injoignables" curl -sf "$P/journaux/"
ecriture=$(docker run --rm --network "${PROJET}_journaux" "$NODE_IMAGE" node -e '
  fetch("http://socket:2375/containers/create", {method: "POST", headers: {"Content-Type": "application/json"},
    body: JSON.stringify({Image: "alpine"})}).then(r => console.log(r.status)).catch(() => console.log("erreur"))')
[ "$ecriture" = 403 ] || echec "le proxy du socket accepte une écriture (réponse : $ecriture)"
echo "  ✓ journaux ; écriture sur le socket Docker refusée (403)"

# 3 bis. Réseau sortant de l'agent : liste blanche, et aucune autre route.
sortie() {  # options curl… : « http_connect http_code », joué dans le conteneur de l'agent
  dc exec -T agent curl -s -o /dev/null --max-time 20 -w '%{http_connect} %{http_code}' "$@" || true
}
npm_admis() { [ "$(sortie https://registry.npmjs.org/ | cut -d' ' -f2)" = 200 ]; }
attendre 60 "le mandataire sortant ne laisse pas passer le registre npm" npm_admis
[ "$(sortie https://api.anthropic.com/ | cut -d' ' -f1)" = 200 ] || echec "le fournisseur du modèle ne passe pas le mandataire"
[ "$(sortie https://example.com/ | cut -d' ' -f1)" = 403 ] || echec "un domaine hors liste passe le mandataire"
[ "$(sortie https://registry.npmjs.org.example.com/ | cut -d' ' -f1)" = 403 ] || echec "un domaine qui imite la liste par suffixe passe"
[ "$(sortie --noproxy '*' https://registry.npmjs.org/ | cut -d' ' -f2)" = 000 ] || echec "l'agent sort sans le mandataire"
echo "  ✓ réseau sortant : fournisseur du modèle et npm admis, hors liste refusé (403), aucune route directe"

# 4. Application par Vite, /api relayé au back ; un parcours avec cookie par le relais.
attendre 180 "Vite ne sert pas l'application" curl -sf "$A/"
curl -sf "$A/" | grep 'id="todoSection"' >/dev/null || echec "la page de l'îlot n'est pas servie"
attendre 120 "le back ne répond pas sur /api/health par Vite" curl -sf "$A/api/health"
JAR="$COPIE/cookies.txt"; COURRIEL="atelier-$$@exemple.invalid"; MDP="$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')"
api() {  # méthode, chemin, corps → code HTTP ; même origine que la page, comme le navigateur
  curl -s -o "$COPIE/reponse.json" -w '%{http_code}' -X "$1" -b "$JAR" -c "$JAR" -H "Origin: $A" \
    $( [ -s "$COPIE/session.hdr" ] && printf '%s' "-H@$COPIE/session.hdr" ) \
    -H 'Content-Type: application/json' ${3:+--data "$3"} "$A$2"
}
[ "$(api POST /api/auth/register "{\"email\":\"$COURRIEL\",\"password\":\"$MDP\"}")" = 201 ] || echec "inscription par le relais refusée ($(cat "$COPIE/reponse.json"))"
# Connexion en deux temps (mot de passe, puis enrôlement du second facteur et code) par le relais,
# comme le navigateur : harness/connexion.py rend l'en-tête de la session complète.
printf '{"email":"%s","password":"%s"}' "$COURRIEL" "$MDP" > "$COPIE/identifiants.json"
python3 -I "$ROOT/harness/connexion.py" session "$A" "$COPIE/identifiants.json" > "$COPIE/session.hdr" \
  || echec "connexion par le relais refusée"
[ "$(api POST /api/todos '{"title":"essai de l atelier"}')" = 201 ] || echec "création d'une tâche par le relais refusée ($(cat "$COPIE/reponse.json"))"
[ "$(api GET /api/todos)" = 200 ] && grep "essai de l atelier" "$COPIE/reponse.json" >/dev/null || echec "la tâche créée n'est pas relue"
echo "  ✓ application par Vite ; inscription, connexion en deux temps et tâche par le relais (cookie et origine)"

# 5. Front : une sauvegarde est servie sans redémarrage.
MARQUE="marque-atelier-$$"
printf '\n<p hidden>%s</p>\n' "$MARQUE" >> "$COPIE/frontend-todos/src/Todos.svelte"
module_marque() { curl -sf "$A/src/Todos.svelte?t=$(date +%s%N)" | grep "$MARQUE" >/dev/null; }
attendre 30 "Vite ne sert pas la modification de l'îlot" module_marque
echo "  ✓ front : la modification de l'îlot est servie"

# 6. Back : une sauvegarde relance uvicorn.
relances() { dc logs back 2>/dev/null | grep -c 'Started server process' || true; }
avant=$(relances)
printf '\n# %s\n' "$MARQUE" >> "$COPIE/app/http/hardening.py"
relance_vue() { [ "$(relances)" -gt "$avant" ]; }
attendre 60 "uvicorn n'a pas relancé le serveur" relance_vue
attendre 60 "le back ne répond plus après la relance" curl -sf "$A/api/health"
echo "  ✓ back : relancé par uvicorn --reload, répond de nouveau"

# 7. Voyant d'architecture et périmètre.
statut() { [ "$(curl -sf "$P/etat/architecture.json" | grep -o '"statut": "[a-z]*"' || true)" = "\"statut\": \"$1\"" ]; }
attendre 60 "voyant pas vert au départ" statut vert
[ -f "$COPIE/atelier/etat/perimetre-base.txt" ] || echec "le garde n'a pas posé l'empreinte d'entrée du périmètre"
ESSAI="$COPIE/app/domain/essai_atelier.py"
printf 'import sqlalchemy\n' > "$ESSAI"
attendre 60 "voyant pas rouge quand le domaine importe sqlalchemy" statut rouge
rm -f "$ESSAI"
attendre 60 "voyant pas revenu au vert" statut vert   # sinon le rouge suivant serait celui-ci, resté
printf 'from app.http import api\n' > "$ESSAI"
attendre 60 "voyant pas rouge quand le domaine dépend de HTTP" statut rouge
printf 'ESSAI = 1\n' > "$ESSAI"
attendre 60 "voyant pas en arbitrage quand la retouche touche le domaine" statut arbitrage
rm -f "$ESSAI"
attendre 60 "voyant pas revenu au vert" statut vert
SCHEMAS="$COPIE/app/http/schemas.py"; CONTRAT="$COPIE/openapi/todos.openapi.json"
cp "$SCHEMAS" "$COPIE/schemas.orig"; cp "$CONTRAT" "$COPIE/contrat.orig"
python3 - "$SCHEMAS" <<'PY'
import sys
p = sys.argv[1]; s = open(p, encoding="utf-8").read()
s = s.replace("class DeleteResult(BaseModel):\n    deleted: bool\n", "class DeleteResult(BaseModel):\n    deleted: bool\n    essai_atelier: bool = False\n", 1)
open(p, "w", encoding="utf-8").write(s)
PY
attendre 60 "voyant pas rouge quand un schéma change sans que le contrat change (C1)" statut rouge
# Amender le contrat à la main (le seul chemin : il ne se régénère pas) fait passer en arbitrage.
python3 -I - "$CONTRAT" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p, encoding="utf-8"))
d["components"]["schemas"]["DeleteResult"]["properties"]["essai_atelier"] = {"type": "boolean", "default": False, "title": "Essai Atelier"}
open(p, "w", encoding="utf-8").write(json.dumps(d, indent=2, ensure_ascii=False) + "\n")
PY
cmp -s "$CONTRAT" "$COPIE/contrat.orig" && echec "le contrat amendé n'a pas changé : l'essai ne prouve rien"
attendre 60 "voyant pas en arbitrage quand le contrat est amendé" statut arbitrage
cp "$COPIE/schemas.orig" "$SCHEMAS"; cp "$COPIE/contrat.orig" "$CONTRAT"
attendre 60 "voyant pas revenu au vert quand schéma et contrat reviennent à l'entrée" statut vert
echo "  ✓ voyant : rouge (infrastructure, couche à rebours, schéma sans contrat), arbitrage (domaine, contrat amendé), vert au retour"

# 8. Hook Stop, joué là où l'agent le joue : dans son conteneur (Python et dépendances du kit).
fin_de_tour_agent() {  # [env…] : code de sortie du hook dans l'agent
  dc exec -T "$@" agent bash -c 'echo "{}" | TMPDIR=/tmp CLAUDE_PROJECT_DIR=/workspace bash harness/hooks/fin-de-tour.sh' >/dev/null 2>&1
}
grep 'FOYER_ATELIER: "1"' "$COPIE/atelier/compose.yml" >/dev/null || echec "FOYER_ATELIER absent de l'agent (atelier/compose.yml)"
grep 'harness/hooks/fin-de-tour.sh' "$COPIE/.claude/settings.json" >/dev/null || echec "hook Stop absent de .claude/settings.json"
printf 'from app.adapter import factory\n' > "$COPIE/app/application/essai_atelier.py"
set +e; fin_de_tour_agent; code=$?; set -e
[ "$code" = 2 ] || echec "fin de tour acceptée en rouge dans l'agent (code $code au lieu de 2)"
rm -f "$COPIE/app/application/essai_atelier.py"
fin_de_tour_agent || echec "fin de tour refusée en vert dans l'agent"
printf 'ESSAI = 1\n' > "$ESSAI"
set +e; fin_de_tour_agent; code=$?; set -e
[ "$code" = 2 ] || echec "fin de tour acceptée dans l'atelier alors que la retouche touche le domaine (code $code)"
fin_de_tour_agent -e FOYER_ATELIER=0 || echec "hors atelier, le périmètre ne devrait pas s'appliquer"
rm -f "$ESSAI"
fin_de_tour_agent || echec "fin de tour refusée dans l'atelier alors que la retouche reste dans l'îlot"
echo "  ✓ agent : fin de tour refusée en rouge et hors du périmètre dans l'atelier (code 2), acceptée sinon"

# 9. Hook pre-commit, joué sur le poste (verify par Docker) : rouge refusé, vert accepté.
g() { git -C "$COPIE" -c user.name=gate -c user.email=gate@exemple.invalid -c commit.gpgsign=false "$@"; }
g init -q && g config core.hooksPath harness/hooks && g add -A && g commit -qm "état initial" >/dev/null \
  || echec "commit initial (vert) refusé"
printf 'from app.http import api\n' > "$ESSAI"
g add -A
if g commit -qm "rouge" >/dev/null 2>&1; then echec "commit accepté avec une architecture rouge"; fi
rm -f "$ESSAI"; g add -A
g commit -qm "vert" --allow-empty >/dev/null 2>&1 || echec "commit refusé avec une architecture verte"
printf '\n' >> "$CONTRAT"; g add -A
if FOYER_ATELIER=1 g commit -qm "contrat depuis l'atelier" >/dev/null 2>&1; then echec "commit du contrat accepté depuis l'atelier"; fi
g reset -q; cp "$COPIE/contrat.orig" "$CONTRAT"
printf '\n<!-- retouche -->\n' >> "$COPIE/frontend-todos/src/Todos.svelte"; g add frontend-todos/src/Todos.svelte
FOYER_ATELIER=1 g commit -qm "retouche de l'îlot" >/dev/null 2>&1 || echec "commit d'une retouche de l'îlot refusé depuis l'atelier"
echo "  ✓ commit : refusé en rouge et, depuis l'atelier, hors du périmètre ; accepté en vert dans l'îlot"

echo "atelier: 🟢 l'atelier démarre, recharge le front et le back, garde l'architecture et le périmètre de la retouche (voyant, fin de tour, commit)."
