#!/usr/bin/env bash
# Gate `cockpit-console` : ta console (ttyd sur tmux) derrière la page du cockpit, et l'accès à
# distance par Tailscale, sans compte réel (exit 0 = 🟢).
#
#   1. sans identifiants, 401 ; avec, la page du terminal, à travers la page du cockpit ;
#   2. git marche dans la console sur Foyer (worktree compris) et sur le produit ;
#   3. ni socket Docker, ni dossier personnel de l'hôte dans la console ;
#   4. une seconde connexion retrouve la session tmux de la première (même shell, même variable) ;
#   5. la page vit sans la console (502 sur /console/, 200 sur /) ;
#   6. exposition : seul 127.0.0.1 est publié, le service d'accès ne publie rien, jamais Funnel.
# Ne prouve pas : l'accès HTTPS réel par Tailscale, qui dépend du compte de la personne (MagicDNS,
# certificats HTTPS) ; à constater depuis un appareil de son réseau.
set -euo pipefail
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FOYER="$(cd "$ICI/../../.." && pwd)"
T="$(mktemp -d "${XDG_CACHE_HOME:-$HOME/.cache}/cockpit-console.XXXXXX")"
export COCKPIT_PROJET=cockpit-console-gate COCKPIT_PORT="${COCKPIT_CONSOLE_PORT:-3592}"
export COCKPIT_PRODUITS="$T/produits.json" COCKPIT_ETAT_DIR="$T/etat" FOYER_DEPOT="$FOYER"
export TTYD_USER=gate TTYD_PASS="gate-$(openssl rand -hex 8)"
P="http://127.0.0.1:$COCKPIT_PORT"
COMPOSE=(docker compose -f "$ICI/compose.yml" -f "$T/compose.produits.yml")
echec() { echo "console: 🔴 $*" >&2; exit 1; }
nettoyer() {
  "${COMPOSE[@]}" --profile agents --profile console --profile tailscale down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$T"
}
trap nettoyer EXIT
attendre() { local n="$1" m="$2"; shift 2; for _ in $(seq "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; echec "$m"; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

# Un produit jetable, dépôt git autonome.
mkdir -p "$T/essai-c/.foyer"
git -C "$T/essai-c" init -q -b main
git -C "$T/essai-c" -c user.name=gate -c user.email=gate@invalid commit -q --allow-empty -m essai
cat > "$T/produits.json" <<EOF
{"produits": [{"nom": "essai-c", "depot": "$T/essai-c", "image": "atelier-kit-actix-agent:local",
  "harnais": "shell", "po": "po", "astreintes": {},
  "sources": [{"nom": "issues", "types": ["doleance"]}]}]}
EOF
mkdir -p "$T/etat/api" "$T/etat/ordres"
python3 "$ICI/app/generer.py" "$COCKPIT_PRODUITS" "$FOYER" "$COCKPIT_ETAT_DIR" "$T/compose.produits.yml" >/dev/null

# 6. Exposition, sur la configuration complète (profils compris).
"${COMPOSE[@]}" --profile agents --profile console --profile tailscale config --format json > "$T/config.json" \
  || echec "la composition complète ne se lit pas"
python3 - "$T/config.json" <<'PY' || exit 1
import json, os, sys
cfg = json.load(open(sys.argv[1], encoding="utf-8"))
for nom, s in cfg["services"].items():
    for p in s.get("ports", []):
        if nom != "page" or p.get("host_ip") != "127.0.0.1":
            sys.exit(f"console: 🔴 {nom} publie un port hors de 127.0.0.1 : {p}")
if cfg["services"]["acces"].get("ports"):
    sys.exit("console: 🔴 le service d'accès publie un port")
vols = [v["source"] for v in cfg["services"]["console"].get("volumes", []) if v.get("type") == "bind"]
if any(v in ("/", "/home", os.path.expanduser("~")) for v in vols):
    sys.exit(f"console: 🔴 la console monte un dossier interdit : {vols}")
PY
grep -qi "AllowFunnel" "$ICI/acces/serve.json" && echec "Funnel est activé dans acces/serve.json"
grep -qiE "TS_(FUNNEL|EXTRA_ARGS)" "$ICI/compose.yml" && echec "le service d'accès reçoit des options Funnel ou libres"
python3 -m json.tool "$ICI/acces/serve.json" >/dev/null || echec "acces/serve.json n'est pas du JSON"
echo "  ✓ exposition : seul 127.0.0.1 publié, l'accès ne publie rien, pas de Funnel"

docker image inspect atelier-kit-actix-agent:local >/dev/null 2>&1 \
  || docker build -q -t atelier-kit-actix-agent:local -f "$FOYER/kit-actix/atelier/images/agent.Dockerfile" \
       "$FOYER/kit-actix/atelier/images" >/dev/null
"${COMPOSE[@]}" up --build -d --quiet-pull api lanceur socket-lecture socket-lanceur page >/dev/null 2>&1 \
  || { "${COMPOSE[@]}" logs --tail 30 >&2; echec "le cockpit ne démarre pas"; }
"${COMPOSE[@]}" --profile console up --build -d console >/dev/null 2>&1 \
  || { "${COMPOSE[@]}" --profile console logs --tail 30 console >&2; echec "la console ne démarre pas"; }
C="$("${COMPOSE[@]}" --profile console ps -q console)"

# 1. Authentification, à travers la page.
attendre 60 "la console ne répond pas derrière la page" curl -sf -u "$TTYD_USER:$TTYD_PASS" "$P/console/"
[ "$(code "$P/console/")" = 401 ] || echec "console sans identifiants : pas 401"
[ "$(code -u "$TTYD_USER:mauvais" "$P/console/")" = 401 ] || echec "console avec un mauvais mot de passe : pas 401"
[ "$(code -u "$TTYD_USER:$TTYD_PASS" "$P/console/")" = 200 ] || echec "console avec identifiants : pas 200"
echo "  ✓ authentification : 401 sans ou avec un mauvais mot de passe, 200 avec"

# 2. git, sur Foyer (worktree compris) et sur le produit.
docker exec "$C" git -C "$FOYER" status --short >/dev/null 2>&1 || echec "git ne marche pas sur Foyer dans la console ($FOYER)"
docker exec "$C" git -C "$T/essai-c" log --oneline -1 >/dev/null 2>&1 || echec "git ne marche pas sur le produit dans la console"
echo "  ✓ git : Foyer et le produit"

# 3. Ni socket, ni dossier personnel de l'hôte.
docker exec "$C" test -e /var/run/docker.sock && echec "le socket Docker est visible dans la console"
for d in "$HOME/.ssh" "$HOME/.claude" "$HOME/.config"; do
  docker exec "$C" test -e "$d" && echec "$d de l'hôte est visible dans la console"
done
echo "  ✓ cloisonnement : ni socket Docker, ni dossier personnel de l'hôte"

# 4. Une seconde connexion retrouve la session de la première.
WS="ws://127.0.0.1:7681/console/ws"
docker exec -i "$C" node - "$WS" "$TTYD_USER" "$TTYD_PASS" "export MARQUE=gate-$$" < "$ICI/tests/session.cjs" \
  || echec "première connexion au terminal impossible"
docker exec "$C" tmux has-session -t foyer 2>/dev/null || echec "la session tmux ne survit pas à la déconnexion"
docker exec -i "$C" node - "$WS" "$TTYD_USER" "$TTYD_PASS" 'echo "$MARQUE" > /tmp/marque' < "$ICI/tests/session.cjs" \
  || echec "seconde connexion au terminal impossible"
[ "$(docker exec "$C" cat /tmp/marque 2>/dev/null)" = "gate-$$" ] || echec "la seconde connexion n'a pas retrouvé la session de la première"
[ "$(docker exec "$C" tmux list-sessions 2>/dev/null | wc -l)" = 1 ] || echec "plusieurs sessions tmux au lieu d'une"
echo "  ✓ session : une seconde connexion retrouve la première (tmux)"

# 5. La page vit sans la console.
docker stop "$C" >/dev/null
[ "$(code "$P/")" = 200 ] || echec "la page tombe quand la console est arrêtée"
[ "$(code -u "$TTYD_USER:$TTYD_PASS" "$P/console/")" = 502 ] || echec "console arrêtée : pas 502"
echo "  ✓ la page vit sans la console"

echo "console: 🟢 ta console répond derrière la page, avec mot de passe, garde sa session, ne voit que les dépôts ; seul 127.0.0.1 est publié."
