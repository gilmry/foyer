#!/usr/bin/env bash
# Gate `atelier` (foyer#76) : l'atelier de retouche UX de kit-php démarre et fait ce qu'il promet.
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
#   6. le back : une sauvegarde dans src/ vide le conteneur compilé de Symfony, et le back répond ;
#   7. le voyant : vert ; rouge quand le domaine dépend de PDO (verify) ou de HTTP (architecture) ;
#      « arbitrage » quand la retouche touche le domaine ou le contrat (openapi/, écrit à la main
#      dans ce kit) ; vert au retour à l'état d'entrée ;
#   8. l'agent ne termine pas son tour en rouge, ni hors du périmètre (hook Stop joué DANS le
#      conteneur de l'agent, code 2) ; hors atelier, le périmètre ne s'applique pas ;
#   9. rien ne se committe en rouge, ni hors du périmètre depuis l'atelier (hook pre-commit).
# Ne prouve pas : l'agent lui-même (aucun jeton de modèle dans un gate), ni la poussée HMR par
# websocket jusqu'au navigateur (on vérifie que Vite sert le module modifié).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJET="atelier-php-gate-$$"
PORT_PILOTAGE="${ATELIER_GATE_PORT:-23002}"
PORT_APP="${ATELIER_GATE_PORT_APP:-24323}"
COPIE="$(mktemp -d)"
NODE_IMAGE="node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb"

export TTYD_USER=gate TTYD_PASS="gate-$$" ATELIER_PORT="$PORT_PILOTAGE" ATELIER_PORT_APP="$PORT_APP" AGENT_HARNAIS=shell
export ATELIER_KIT_SECRET="$(openssl rand -hex 32)"
export ATELIER_TODO_MFA_KEY="$(openssl rand -hex 32)"
# Mode complet, comme atelier/lancer.sh : la base et le back sont au profil `complet` ; sans lui,
# compose ne les démarre pas et Vite ne trouve pas `back` (défaut corrigé le 2026-12-22).
export COMPOSE_PROFILES=complet ATELIER_MODE=complet ATELIER_API=http://back:8080
dc() { docker compose -p "$PROJET" -f "$COPIE/atelier/compose.yml" "$@"; }

fin() {
  local code=$?
  if [ "$code" != 0 ]; then echo "--- derniers journaux ---"; dc logs --tail 30 2>/dev/null || true; fi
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
mkdir -p "$COPIE/atelier/etat" "$COPIE/vendor" "$COPIE/var"   # points de montage des volumes du back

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
echo "  … composer install et migrations du back (premier démarrage)"
attendre 900 "le back ne répond pas sur /api/health par Vite" curl -sf "$A/api/health"
JAR="$COPIE/cookies.txt"; COURRIEL="atelier-$$@exemple.invalid"; MDP="$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')"
api() {  # méthode, chemin, corps → code HTTP ; même origine que la page, comme le navigateur
  curl -s -o "$COPIE/reponse.json" -w '%{http_code}' -X "$1" -b "$JAR" -c "$JAR" -H "Origin: $A" \
    -H 'Content-Type: application/json' ${3:+--data "$3"} "$A$2"
}
[ "$(api POST /api/register "{\"email\":\"$COURRIEL\",\"password\":\"$MDP\"}")" = 202 ] || echec "inscription par le relais refusée ($(cat "$COPIE/reponse.json"))"
[ "$(api POST /api/login "{\"email\":\"$COURRIEL\",\"password\":\"$MDP\"}")" = 200 ] || echec "connexion par le relais refusée ($(cat "$COPIE/reponse.json"))"
# Second facteur exigé (ADR-003) : le compte neuf l'enrôle par le relais, code calculé par harness/connexion.py.
grep -q '"step":"enrolement"' "$COPIE/reponse.json" || echec "la connexion n'annonce pas l'enrôlement du second facteur ($(cat "$COPIE/reponse.json"))"
[ "$(api POST /api/auth/second-factor/enrolment)" = 200 ] || echec "enrôlement par le relais refusé ($(cat "$COPIE/reponse.json"))"
( umask 077; printf '{"totp":"%s","dernier_pas":null}' "$(sed -n 's/.*"secret":"\([A-Z2-7]*\)".*/\1/p' "$COPIE/reponse.json")" > "$COPIE/compte.json.2fa"; echo '{}' > "$COPIE/compte.json" )
[ "$(api POST /api/auth/second-factor/enrolment/confirm "{\"code\":\"$(python3 -I "$ROOT/harness/connexion.py" code "$COPIE/compte.json")\"}")" = 200 ] \
  || echec "confirmation du second facteur par le relais refusée ($(cat "$COPIE/reponse.json"))"
[ "$(api POST /api/todos '{"title":"essai de l atelier"}')" = 201 ] || echec "création d'une tâche par le relais refusée ($(cat "$COPIE/reponse.json"))"
[ "$(api GET /api/todos)" = 200 ] && grep "essai de l atelier" "$COPIE/reponse.json" >/dev/null || echec "la tâche créée n'est pas relue"
echo "  ✓ application par Vite ; inscription, connexion, second facteur et tâche par le relais (cookie et origine)"

# 5. Front : une sauvegarde est servie sans redémarrage.
MARQUE="marque-atelier-$$"
printf '\n<p hidden>%s</p>\n' "$MARQUE" >> "$COPIE/frontend-todos/src/Todos.svelte"
module_marque() { curl -sf "$A/src/Todos.svelte?t=$(date +%s%N)" | grep "$MARQUE" >/dev/null; }
attendre 30 "Vite ne sert pas la modification de l'îlot" module_marque
echo "  ✓ front : la modification de l'îlot est servie"

# 6. Back : une sauvegarde dans src/ vide le conteneur compilé de Symfony ; le back répond, et la
#    session ouverte avant tient toujours (elle vit dans var/, pas dans le cache).
relances() { dc logs back 2>/dev/null | grep -c '\[back\] rechargé' || true; }
avant=$(relances)
printf '\n// %s\n' "$MARQUE" >> "$COPIE/src/Http/SecurityHeaders.php"
relance_vue() { [ "$(relances)" -gt "$avant" ]; }
attendre 60 "le back n'a pas vidé son conteneur compilé après la sauvegarde" relance_vue
attendre 120 "le back ne répond plus après la sauvegarde" curl -sf "$A/api/health"
[ "$(api GET /api/todos)" = 200 ] || echec "après la sauvegarde, la session ou la liste ne répond plus"
echo "  ✓ back : conteneur compilé vidé à la sauvegarde, répond de nouveau, session conservée"

# 7. Voyant d'architecture et périmètre.
statut() { [ "$(curl -sf "$P/etat/architecture.json" | grep -o '"statut":"[a-z]*"' || true)" = "\"statut\":\"$1\"" ]; }
attendre 60 "voyant pas vert au départ" statut vert
[ -f "$COPIE/atelier/etat/perimetre-base.txt" ] || echec "le garde n'a pas posé l'empreinte d'entrée du périmètre"
ESSAI="$COPIE/src/Domain/Todo/EssaiAtelier.php"
classe() { printf '<?php\n\ndeclare(strict_types=1);\n\nnamespace TodoApp\\Domain\\Todo;\n\n%s\nfinal class EssaiAtelier\n{\n%s\n}\n' "$1" "$2" > "$ESSAI"; }
classe '' '    public function f(\PDO $p): void {}'
attendre 60 "voyant pas rouge quand le domaine dépend de PDO" statut rouge
rm -f "$ESSAI"
attendre 60 "voyant pas revenu au vert" statut vert   # sinon le rouge suivant serait celui-ci, resté
classe 'use TodoApp\Http\Request;' ''
attendre 60 "voyant pas rouge quand le domaine dépend de HTTP" statut rouge
classe '' '    public const ESSAI = 1;'
attendre 60 "voyant pas en arbitrage quand la retouche touche le domaine" statut arbitrage
rm -f "$ESSAI"
attendre 60 "voyant pas revenu au vert" statut vert
CONTRAT="$COPIE/openapi/todos.openapi.json"
cp "$CONTRAT" "$COPIE/contrat.orig"
printf '\n' >> "$CONTRAT"
attendre 60 "voyant pas en arbitrage quand la retouche touche le contrat" statut arbitrage
cp "$COPIE/contrat.orig" "$CONTRAT"
attendre 60 "voyant pas revenu au vert quand le contrat revient à son état d'entrée" statut vert
echo "  ✓ voyant : rouge (PDO dans le domaine, couche à rebours), arbitrage (domaine, contrat), vert au retour"

# 8. Hook Stop, joué là où l'agent le joue : dans son conteneur (PHP du kit).
fin_de_tour_agent() {  # [env…] : code de sortie du hook dans l'agent
  dc exec -T "$@" agent bash -c 'echo "{}" | TMPDIR=/tmp CLAUDE_PROJECT_DIR=/workspace bash harness/hooks/fin-de-tour.sh' >/dev/null 2>&1
}
grep 'FOYER_ATELIER: "1"' "$COPIE/atelier/compose.yml" >/dev/null || echec "FOYER_ATELIER absent de l'agent (atelier/compose.yml)"
grep 'harness/hooks/fin-de-tour.sh' "$COPIE/.claude/settings.json" >/dev/null || echec "hook Stop absent de .claude/settings.json"
ESSAI_APP="$COPIE/src/Application/Todo/EssaiAtelier.php"
printf '<?php\n\ndeclare(strict_types=1);\n\nnamespace TodoApp\\Application\\Todo;\n\nuse TodoApp\\Adapter\\Services;\n\nfinal class EssaiAtelier\n{\n}\n' > "$ESSAI_APP"
set +e; fin_de_tour_agent; code=$?; set -e
[ "$code" = 2 ] || echec "fin de tour acceptée en rouge dans l'agent (code $code au lieu de 2)"
rm -f "$ESSAI_APP"
fin_de_tour_agent || echec "fin de tour refusée en vert dans l'agent"
classe '' '    public const ESSAI = 1;'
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
classe 'use TodoApp\Http\Request;' ''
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
