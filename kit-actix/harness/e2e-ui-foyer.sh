#!/usr/bin/env bash
# Gate `ui-foyer` (foyer#78) : l'UI Foyer v0, dans la page de pilotage de l'atelier, montre qui
# pilote et lance les commandes Foyer dans le terminal de l'agent, sans rien laisser passer du
# journal vers la page. Joué sur une COPIE jetable du kit, en mode maquette (léger : ni base ni
# back), avec un agent shell (AGENT_HARNAIS=shell, aucun modèle), détruit à la fin.
#
# Prouve :
#   1. le journal : liste fermée de types, noms en [a-z0-9-] ; tout le reste est refusé ;
#   2. les hooks de Claude Code : une commande /foyer-* reconnue est journalisée par son nom, et
#      rien d'autre du prompt (un faux secret ne laisse aucune trace) ; rôle et skill ; code 0 sur
#      une entrée illisible ;
#   3. l'agent voit le cœur Foyer (/foyer) et les commandes du projet, n'écrit pas dans atelier/etat,
#      et ses événements portent le pilote authentifié ;
#   4. le garde valide le journal et le registre : lignes piégées ou inconnues écartées et comptées,
#      porte et arbitrages du registre lus ;
#   5. dans Chromium : la page affiche rôle et gates en texte, aucune balise du journal n'est rendue,
#      et le bouton « État » écrit /foyer-status dans le terminal et le soumet.
# Ne prouve pas : les noms de champs des hooks sur un vrai tour de Claude Code (aucun jeton de
# modèle dans un gate) ; Traefik, le back FastAPI et le flux SSE de l'ADR-005, hors de la v0.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJET="ui-foyer-gate-$$"
PORT_PILOTAGE="${UI_GATE_PORT:-23200}"
PORT_APP="${UI_GATE_PORT_APP:-24521}"
COPIE="$(mktemp -d)"

TODO_MFA_KEY="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"; export TODO_MFA_KEY  # second facteur (ADR-009)
export TTYD_USER=gate TTYD_PASS="gate-$$" ATELIER_PORT="$PORT_PILOTAGE" ATELIER_PORT_APP="$PORT_APP"
export COMPOSE_PROFILES=maquette ATELIER_MODE=maquette ATELIER_API=http://simulation:4010 AGENT_HARNAIS=shell
if [ -f "$ROOT/../pilote/BOOTSTRAP.md" ]; then export FOYER_DEPOT; FOYER_DEPOT="$(cd "$ROOT/.." && pwd)"; fi
dc() { docker compose -p "$PROJET" -f "$COPIE/atelier/compose.yml" "$@"; }

fin() {
  local code=$?
  if [ "$code" != 0 ]; then echo "--- derniers journaux ---"; dc logs --tail 20 garde agent pilotage 2>/dev/null || true; fi
  COMPOSE_PROFILES=complet,maquette dc down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$COPIE"
  exit "$code"
}
trap fin EXIT
echec() { echo "ui-foyer: 🔴 $*"; exit 1; }
attendre() {  # secondes, description, commande…
  local n="$1" quoi="$2"; shift 2
  for _ in $(seq 1 "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done
  echec "$quoi (après ${n} s)"
}

( cd "$ROOT" && git ls-files -co --exclude-standard -z | xargs -0 cp --parents -t "$COPIE" )
mkdir -p "$COPIE/atelier/etat" "$COPIE/.foyer"
J="$COPIE/.foyer/evenements.jsonl"
ev() { FOYER_JOURNAL="$J" bash "$COPIE/harness/evenement.sh" "$@"; }

# 1. L'écrivain du journal refuse tout ce qui n'a pas sa forme.
for refus in "role <img>" "inconnu x" "gate verify peut-etre" "skill Cycle_Dev"; do
  # shellcheck disable=SC2086
  if ev $refus 2>/dev/null; then echec "le journal accepte « $refus »"; fi
done
[ ! -s "$J" ] || echec "un refus a quand même écrit dans le journal"
echo "  ✓ journal : types en liste fermée, noms en [a-z0-9-], le reste refusé sans rien écrire"

# 2. Les hooks de Claude Code.
H="$COPIE/harness/hooks/journal-claude.sh"
hook() { FOYER_JOURNAL="$J" bash "$H"; }
echo '{"prompt":"/foyer-next et voici sk-ant-FAUXSECRET-123"}' | hook
echo '{"prompt":"fais ceci /foyer-next"}' | hook
echo '{"tool_name":"Task","tool_input":{"subagent_type":"foyer-extracteur-couche"}}' | hook
echo '{"tool_name":"Skill","tool_input":{"skill":"cycle-dev"}}' | hook
echo '{"tool_name":"Read","tool_input":{"file_path":"/foyer/skills/retouche-ux.md"}}' | hook
echo 'pas du json' | hook || echec "le hook bloque sur une entrée illisible"
grep -q 'sk-ant' "$J" && echec "un morceau du prompt est entré dans le journal"
[ "$(grep -c '"type":"commande","nom":"foyer-next"' "$J")" = 1 ] || echec "la commande /foyer-next n'est pas journalisée une seule fois"
grep -q '"type":"role","nom":"extracteur-couche"' "$J" || echec "le sous-agent foyer-extracteur-couche n'est pas journalisé"
grep -q '"type":"skill","nom":"cycle-dev"' "$J" || echec "l'outil Skill n'est pas journalisé"
grep -q '"type":"skill","nom":"retouche-ux"' "$J" || echec "la lecture d'un skill n'est pas journalisée"
grep -q '"hooks"' "$COPIE/.claude/settings.json" && grep -q 'journal-claude.sh' "$COPIE/.claude/settings.json" \
  || echec "hooks du journal absents de .claude/settings.json"
echo "  ✓ hooks : commande par son nom seul, rôle, skill ; aucun reste du prompt ; jamais bloquants"

# Un registre fictif et des lignes piégées, écrites à la main comme le ferait un agent égaré.
cat > "$COPIE/PROJET.md" <<'REGISTRE'
# État Foyer — essai du gate
- **Porte active** : `nouveau`
- **Phase / étape** : Phase C · story 2
### 🔴 En attente (l'humain doit trancher une MODALITÉ)
| Le | Point | Options |
|---|---|---|
| 2026-11-29 | migration de schéma | A, B |
### ✅ Tranchés
REGISTRE
ev gate e2e-smoke rouge; ev gate verify vert
printf '%s\n' '{"quand":"2026-11-29T12:00:00Z","type":"role","nom":"<img src=x onerror=alert(1)>"}' \
  '{"quand":"2026-11-29T12:00:00Z","type":"inconnu","nom":"x"}' 'pas du json' >> "$J"

echo "▶ démarrage ($PROJET, pilotage :$PORT_PILOTAGE)"
dc up --build -d --quiet-pull >"$COPIE/demarrage.log" 2>&1 || { tail -20 "$COPIE/demarrage.log"; echec "la composition ne démarre pas"; }
P="http://127.0.0.1:$PORT_PILOTAGE"
attendre 120 "page de pilotage injoignable" curl -sf "$P/"

# 3. L'agent : cœur Foyer, commandes du projet, état en lecture seule, pilote authentifié.
attendre 60 "l'agent ne démarre pas" dc exec -T agent true
if [ -n "${FOYER_DEPOT:-}" ]; then
  dc exec -T agent test -f /foyer/pilote/BOOTSTRAP.md || echec "le cœur Foyer n'est pas monté sur /foyer"
  dc exec -T agent test -f /foyer/pilote/adapters/claude/commands/foyer-status.md || echec "la commande foyer-status du cœur est introuvable"
fi
dc exec -T agent test -f /workspace/.claude/commands/foyer-status.md || echec "la commande /foyer-status du projet manque"
dc exec -T agent test -f /workspace/.claude/agents/foyer-gate-runner.md || echec "le sous-agent foyer-gate-runner du projet manque"
if dc exec -T agent sh -c 'touch /workspace/atelier/etat/essai' 2>/dev/null; then echec "l'agent écrit dans atelier/etat"; fi
dc exec -T agent bash /workspace/harness/evenement.sh role extracteur-couche
grep -q '"pilote":"gate","type":"role","nom":"extracteur-couche"' "$J" || echec "l'événement de l'agent ne porte pas le pilote authentifié"
echo "  ✓ agent : cœur Foyer${FOYER_DEPOT:+ sur /foyer}, commandes et sous-agents du projet, état en lecture seule, pilote authentifié"

# 4. Le garde valide et rend l'état du pilote.
etat() { curl -sf "$P/etat/pilote.json" 2>/dev/null || true; }
pilote_pret() { etat | grep '"pilote":"gate"' >/dev/null; }
attendre 30 "le garde ne rend pas l'état du pilote" pilote_pret
E="$(etat)"
grep '"role":{"nom":"extracteur-couche"' <<<"$E" >/dev/null || echec "rôle absent de l'état du pilote"
grep '"porte":"nouveau"' <<<"$E" >/dev/null || echec "porte du registre non lue"
grep '"arbitrages":1' <<<"$E" >/dev/null || echec "arbitrage en attente du registre non compté"
grep '"ignorees":3' <<<"$E" >/dev/null || echec "les trois lignes piégées ne sont pas toutes écartées"
grep -q '<img' <<<"$E" && echec "une balise du journal est passée dans l'état du pilote"
echo "  ✓ garde : lignes piégées écartées et comptées, porte et arbitrage du registre lus"

# 5. Dans un navigateur.
docker run --rm --network host -e UI_BASE_URL="$P" -e UI_USER="$TTYD_USER" -e UI_PASS="$TTYD_PASS" \
  -e UI_ROLE_ATTENDU=extracteur-couche \
  -v "$ROOT/harness/visual/ui-foyer.mjs:/app/harness/visual/ui-foyer.mjs:ro" \
  todo-kit-visual:local node ui-foyer.mjs || echec "la page ou le bouton ne tiennent pas leur promesse"

echo "ui-foyer: 🟢 la page montre qui pilote, en texte, et lance les commandes Foyer dans le terminal."
