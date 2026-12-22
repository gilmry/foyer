#!/usr/bin/env bash
# Gate `atelier` (foyer#62, #73) : l'atelier de retouche UX démarre et fait ce qu'il promet.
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
#   4. l'application répond par Vite, et /api passe au back (/api/health) ;
#   5. le front : une sauvegarde dans l'îlot est servie par Vite sans redémarrage ;
#   6. le back : une sauvegarde dans src/ relance le serveur (cargo watch), qui répond de nouveau ;
#   7. le voyant d'architecture : vert, rouge quand une couche pure importe sqlx (verify) ou quand
#      le domaine dépend de HTTP (architecture), vert après retrait ; « arbitrage » quand la retouche
#      touche le contrat (perimetre), vert quand il revient à son état d'entrée ;
#   8. l'agent ne termine pas son tour en rouge, ni hors du périmètre dans l'atelier (hook Stop,
#      harness/hooks/fin-de-tour.sh : code 2) ; hors atelier, le périmètre ne s'applique pas ;
#   9. rien ne se committe en rouge, ni hors du périmètre depuis l'atelier (hook pre-commit,
#      core.hooksPath=harness/hooks).
# Ne prouve pas : l'agent lui-même (aucun jeton de modèle dans un gate), ni la poussée HMR par
# websocket jusqu'au navigateur (on vérifie que Vite sert le module modifié).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJET="atelier-gate-$$"
PORT_PILOTAGE="${ATELIER_GATE_PORT:-23000}"
PORT_APP="${ATELIER_GATE_PORT_APP:-24321}"
DELAI_BACK="${ATELIER_GATE_DELAI_BACK:-1500}"   # première compilation du back, en secondes
COPIE="$(mktemp -d)"
NODE_IMAGE="node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb"

TODO_MFA_KEY="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"; export TODO_MFA_KEY  # second facteur (ADR-009)
export TTYD_USER=gate TTYD_PASS="gate-$$" ATELIER_PORT="$PORT_PILOTAGE" ATELIER_PORT_APP="$PORT_APP"
export COMPOSE_PROFILES=complet ATELIER_MODE=complet ATELIER_API=http://back:8080
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"
dc() { docker compose -p "$PROJET" -f "$COPIE/atelier/compose.yml" "$@"; }

fin() {
  local code=$?
  if [ "$code" != 0 ]; then echo "--- derniers journaux ---"; dc logs --tail 30 2>/dev/null || true; fi
  dc down -v --remove-orphans >/dev/null 2>&1 || true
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

# 4. Application par Vite, /api relayé au back (première compilation : longue).
attendre 120 "Vite ne sert pas l'application" curl -sf "$A/"
curl -sf "$A/" | grep 'id="todoSection"' >/dev/null || echec "la page de l'îlot n'est pas servie"
echo "  … compilation du back (jusqu'à ${DELAI_BACK} s la première fois)"
attendre "$DELAI_BACK" "le back ne répond pas sur /api/health par Vite" curl -sf "$A/api/health"
echo "  ✓ application par Vite, /api/health par le relais"

# 5. Front : une sauvegarde est servie sans redémarrage.
MARQUE="marque-atelier-$$"
printf '\n<p hidden>%s</p>\n' "$MARQUE" >> "$COPIE/frontend-todos/src/Todos.svelte"
module_marque() { curl -sf "$A/src/Todos.svelte?t=$(date +%s%N)" | grep -- "$MARQUE" >/dev/null; }
attendre 30 "Vite ne sert pas la modification de l'îlot" module_marque
echo "  ✓ front : la modification de l'îlot est servie"

# 6. Back : une sauvegarde relance le serveur.
relances() { dc logs back 2>/dev/null | grep -c '\[Running' || true; }
avant=$(relances)
printf '\n// %s\n' "$MARQUE" >> "$COPIE/src/main.rs"
relance_vue() { [ "$(relances)" -gt "$avant" ]; }
attendre 300 "cargo watch n'a pas relancé le serveur" relance_vue
attendre 300 "le back ne répond plus après la relance" curl -sf "$A/api/health"
echo "  ✓ back : relancé par cargo watch, répond de nouveau"

# 7. Voyant d'architecture.
statut() { node_statut=$(curl -sf "$P/etat/architecture.json" | grep -o '"statut":"[a-z]*"' || true); [ "$node_statut" = "\"statut\":\"$1\"" ]; }
attendre 30 "voyant pas vert au départ" statut vert
printf 'use sqlx::PgPool;\n' > "$COPIE/src/domain/essai_atelier.rs"
attendre 30 "voyant pas rouge quand le domaine importe sqlx" statut rouge
rm -f "$COPIE/src/domain/essai_atelier.rs"
attendre 30 "voyant pas revenu au vert" statut vert
printf 'use crate::http::routes;\n' > "$COPIE/src/domain/essai_atelier.rs"
attendre 30 "voyant pas rouge quand le domaine dépend de HTTP" statut rouge
rm -f "$COPIE/src/domain/essai_atelier.rs"
attendre 30 "voyant pas revenu au vert" statut vert
[ -f "$COPIE/atelier/etat/perimetre-base.txt" ] || echec "le garde n'a pas posé l'empreinte d'entrée du périmètre"
CONTRAT="$COPIE/openapi/todos.openapi.json"
cp "$CONTRAT" "$COPIE/contrat.orig"
printf '\n' >> "$CONTRAT"
attendre 30 "voyant pas en arbitrage quand la retouche touche le contrat" statut arbitrage
cp "$COPIE/contrat.orig" "$CONTRAT"
attendre 30 "voyant pas revenu au vert quand le contrat revient à son état d'entrée" statut vert
echo "  ✓ voyant : rouge sur une crate d'infrastructure et sur une couche à rebours, arbitrage sur le contrat, vert après retrait"

# 8. Hook Stop : la fin de tour est refusée en rouge, acceptée en vert.
fin_de_tour() { echo '{}' | TMPDIR="$COPIE" CLAUDE_PROJECT_DIR="$COPIE" bash "$COPIE/harness/hooks/fin-de-tour.sh" 2>/dev/null; }
grep -q 'FOYER_ATELIER: "1"' "$COPIE/atelier/compose.yml" || echec "FOYER_ATELIER absent de l'agent (atelier/compose.yml)"
grep -q 'harness/hooks/fin-de-tour.sh' "$COPIE/.claude/settings.json" || echec "hook Stop absent de .claude/settings.json"
printf 'use crate::adapter::identity;\n' > "$COPIE/src/application/essai_atelier.rs"
set +e; fin_de_tour; code=$?; set -e
[ "$code" = 2 ] || echec "fin de tour acceptée en rouge (code $code au lieu de 2)"
rm -f "$COPIE/src/application/essai_atelier.rs"
fin_de_tour || echec "fin de tour refusée en vert"
printf 'touche le domaine\n' > "$COPIE/src/domain/essai_atelier.txt"
set +e; FOYER_ATELIER=1 fin_de_tour; code=$?; set -e
[ "$code" = 2 ] || echec "fin de tour acceptée dans l'atelier alors que la retouche touche le domaine (code $code)"
fin_de_tour || echec "hors atelier, le périmètre ne devrait pas s'appliquer"
rm -f "$COPIE/src/domain/essai_atelier.txt"
FOYER_ATELIER=1 fin_de_tour || echec "fin de tour refusée dans l'atelier alors que la retouche reste dans l'îlot"
echo "  ✓ agent : fin de tour refusée en rouge et hors du périmètre dans l'atelier (code 2), acceptée sinon"

# 9. Hook pre-commit : un commit rouge est refusé, un commit vert passe.
g() { git -C "$COPIE" -c user.name=gate -c user.email=gate@exemple.invalid -c commit.gpgsign=false "$@"; }
g init -q && g config core.hooksPath harness/hooks && g add -A && g commit -qm "état initial" >/dev/null \
  || echec "commit initial (vert) refusé"
printf 'use crate::http::routes;\n' > "$COPIE/src/domain/essai_atelier.rs"
g add -A
if g commit -qm "rouge" >/dev/null 2>&1; then echec "commit accepté avec une architecture rouge"; fi
rm -f "$COPIE/src/domain/essai_atelier.rs"; g add -A
g commit -qm "vert" --allow-empty >/dev/null 2>&1 || echec "commit refusé avec une architecture verte"
printf '\n' >> "$CONTRAT"; g add -A
if FOYER_ATELIER=1 g commit -qm "contrat depuis l'atelier" >/dev/null 2>&1; then echec "commit du contrat accepté depuis l'atelier"; fi
g reset -q; cp "$COPIE/contrat.orig" "$CONTRAT"
printf '\n<!-- retouche -->\n' >> "$COPIE/frontend-todos/src/Todos.svelte"; g add frontend-todos/src/Todos.svelte
FOYER_ATELIER=1 g commit -qm "retouche de l'îlot" >/dev/null 2>&1 || echec "commit d'une retouche de l'îlot refusé depuis l'atelier"
echo "  ✓ commit : refusé en rouge et, depuis l'atelier, hors du périmètre ; accepté en vert dans l'îlot"

echo "atelier: 🟢 l'atelier démarre, recharge le front et le back, garde l'architecture et le périmètre de la retouche (voyant, fin de tour, commit)."
