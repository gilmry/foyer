#!/usr/bin/env bash
# Lance le cockpit Foyer v0 sur ce poste, puis donne l'adresse de sa page.
#
#   bash pilote/ui/cockpit/lancer.sh             démarre (construit l'image du cockpit la première fois)
#   bash pilote/ui/cockpit/lancer.sh --arreter   arrête tout, instances comprises
#
# produits.json (ignoré par git, modèle : produits.example.json) déclare les produits suivis, leurs
# sources et leurs astreintes. Secrets : secrets.sops.env (SOPS et age) ou l'environnement :
# TTYD_USER et TTYD_PASS (terminal des instances), CLAUDE_CODE_OAUTH_TOKEN (le jeton de la personne
# qui en répond, en mémoire seulement), SIGNAL_<PRODUIT>_<SOURCE> (32 caractères au moins, secret
# de signature de chaque source qui pousse ses signaux).
set -euo pipefail
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export FOYER_DEPOT="${FOYER_DEPOT:-$(cd "$ICI/../../.." && pwd)}"
export COCKPIT_PRODUITS="${COCKPIT_PRODUITS:-$ICI/produits.json}"
export COCKPIT_ETAT_DIR="${COCKPIT_ETAT_DIR:-$ICI/etat}"
GENERE="${COCKPIT_GENERE:-$ICI/compose.produits.yml}"
arret() { echo "cockpit : $*" >&2; exit 1; }
command -v docker >/dev/null || arret "docker introuvable"
COMPOSE=(docker compose -f "$ICI/compose.yml" -f "$GENERE")

if [ "${1:-}" = --arreter ]; then
  [ -f "$GENERE" ] || arret "rien à arrêter ($GENERE absent)"
  "${COMPOSE[@]}" --profile agents down; exit 0
fi
[ -z "${1:-}" ] || arret "option inconnue : $1 (--arreter)"
[ -f "$COCKPIT_PRODUITS" ] || arret "$COCKPIT_PRODUITS absent : le créer depuis produits.example.json"

SECRETS="$ICI/secrets.sops.env"
if [ -f "$SECRETS" ]; then
  command -v sops >/dev/null || arret "sops introuvable pour déchiffrer $SECRETS"
  set -a; source <(sops decrypt --output-type dotenv "$SECRETS"); set +a   # en mémoire, jamais en clair sur disque
fi
[ -n "${TTYD_USER:-}" ] && [ -n "${TTYD_PASS:-}" ] || arret "TTYD_USER et TTYD_PASS manquants"

mkdir -p "$COCKPIT_ETAT_DIR/api" "$COCKPIT_ETAT_DIR/ordres"
agents="$(python3 "$ICI/app/generer.py" "$COCKPIT_PRODUITS" "$FOYER_DEPOT" "$COCKPIT_ETAT_DIR" "$GENERE")"

# L'image d'agent est celle de l'atelier du kit-actix ; construite ici si le poste ne l'a pas.
docker image inspect atelier-kit-actix-agent:local >/dev/null 2>&1 \
  || docker build -q -t atelier-kit-actix-agent:local -f "$FOYER_DEPOT/kit-actix/atelier/images/agent.Dockerfile" \
       "$FOYER_DEPOT/kit-actix/atelier/images" >/dev/null

"${COMPOSE[@]}" up --build -d api lanceur socket-lecture socket-lanceur page
# shellcheck disable=SC2086
"${COMPOSE[@]}" --profile agents create $agents
echo ""
echo "Cockpit prêt : http://127.0.0.1:${COCKPIT_PORT:-3100}/"
echo "  instances déclarées : $agents (arrêtées ; un signal routé en démarre une)"
echo "  arrêter             : bash pilote/ui/cockpit/lancer.sh --arreter"
