#!/usr/bin/env bash
# Lance le cockpit Foyer v0 sur ce poste, puis donne l'adresse de sa page.
#
#   bash pilote/ui/cockpit/lancer.sh               démarre le cockpit et ta console (ttyd sur tmux)
#   bash pilote/ui/cockpit/lancer.sh --tailscale   idem, plus l'accès à distance par ton réseau
#                                                  Tailscale (HTTPS, aucun port ouvert sur internet)
#   bash pilote/ui/cockpit/lancer.sh --arreter     arrête tout, instances comprises
#
# produits.json (ignoré par git, modèle : produits.example.json) déclare les produits suivis, leurs
# sources et leurs astreintes. Secrets : secrets.sops.env (SOPS et age) ou l'environnement :
# TTYD_USER et TTYD_PASS (terminal des instances), CLAUDE_CODE_OAUTH_TOKEN (le jeton de la personne
# qui en répond, en mémoire seulement), SIGNAL_<PRODUIT>_<SOURCE> (32 caractères au moins, secret
# de signature de chaque source qui pousse ses signaux). Sans TTYD_USER ni TTYD_PASS, un mot de
# passe est tiré une fois et gardé dans etat/terminal.env (lisible par toi seul, ignoré par git).
set -euo pipefail
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export FOYER_DEPOT="${FOYER_DEPOT:-$(cd "$ICI/../../.." && pwd)}"
export COCKPIT_PRODUITS="${COCKPIT_PRODUITS:-$ICI/produits.json}"
export COCKPIT_ETAT_DIR="${COCKPIT_ETAT_DIR:-$ICI/etat}"
GENERE="${COCKPIT_GENERE:-$ICI/compose.produits.yml}"
arret() { echo "cockpit : $*" >&2; exit 1; }
command -v docker >/dev/null || arret "docker introuvable"
COMPOSE=(docker compose -f "$ICI/compose.yml" -f "$GENERE")

TAILSCALE=0
case "${1:-}" in
  --arreter)
    [ -f "$GENERE" ] || arret "rien à arrêter ($GENERE absent)"
    "${COMPOSE[@]}" --profile agents --profile console --profile tailscale down; exit 0 ;;
  --tailscale) TAILSCALE=1 ;;
  "") ;;
  *) arret "option inconnue : $1 (--tailscale, --arreter)" ;;
esac
[ -f "$COCKPIT_PRODUITS" ] || arret "$COCKPIT_PRODUITS absent : le créer depuis produits.example.json"

SECRETS="$ICI/secrets.sops.env"
if [ -f "$SECRETS" ]; then
  command -v sops >/dev/null || arret "sops introuvable pour déchiffrer $SECRETS"
  set -a; source <(sops decrypt --output-type dotenv "$SECRETS"); set +a   # en mémoire, jamais en clair sur disque
fi
mkdir -p "$COCKPIT_ETAT_DIR/api" "$COCKPIT_ETAT_DIR/ordres"
TERMINAL_ENV="$COCKPIT_ETAT_DIR/terminal.env"
if [ -z "${TTYD_USER:-}" ] || [ -z "${TTYD_PASS:-}" ]; then
  if [ ! -f "$TERMINAL_ENV" ]; then
    ( umask 077; printf 'TTYD_USER=foyer\nTTYD_PASS=%s\n' "$(openssl rand -base64 24 | tr -d '/+=')" > "$TERMINAL_ENV" )
  fi
  set -a; source "$TERMINAL_ENV"; set +a
fi
agents="$(python3 "$ICI/app/generer.py" "$COCKPIT_PRODUITS" "$FOYER_DEPOT" "$COCKPIT_ETAT_DIR" "$GENERE")"

# L'image d'agent est celle de l'atelier du kit-actix ; construite ici si le poste ne l'a pas.
docker image inspect atelier-kit-actix-agent:local >/dev/null 2>&1 \
  || docker build -q -t atelier-kit-actix-agent:local -f "$FOYER_DEPOT/kit-actix/atelier/images/agent.Dockerfile" \
       "$FOYER_DEPOT/kit-actix/atelier/images" >/dev/null

"${COMPOSE[@]}" up --build -d api lanceur socket-lecture socket-lanceur page
"${COMPOSE[@]}" --profile console up --build -d console
# shellcheck disable=SC2086
"${COMPOSE[@]}" --profile agents create $agents
echo ""
echo "Cockpit prêt : http://127.0.0.1:${COCKPIT_PORT:-3100}/"
echo "  ta console          : http://127.0.0.1:${COCKPIT_PORT:-3100}/console/"
[ -f "$TERMINAL_ENV" ] && echo "  identifiants        : $TERMINAL_ENV (à lire toi-même ; terminaux de la console et des instances)"
if [ "$TAILSCALE" = 1 ]; then
  # Le service d'accès abandonne une connexion interactive au bout d'une minute : s'il n'est pas
  # relié, on l'arrête et un conteneur d'un coup, sur le même volume, attend la connexion 15 min.
  TS=(--profile tailscale)
  relie() { docker exec "$("${COMPOSE[@]}" "${TS[@]}" ps -q acces)" tailscale --socket=/tmp/tailscaled.sock status --json 2>/dev/null \
              | grep -q '"BackendState": *"Running"'; }
  "${COMPOSE[@]}" "${TS[@]}" up -d acces
  for _ in $(seq 20); do relie && break; sleep 1; done
  if ! relie; then
    "${COMPOSE[@]}" "${TS[@]}" stop acces >/dev/null
    "${COMPOSE[@]}" "${TS[@]}" run -d --rm --no-deps --name cockpit-tailscale-connexion --entrypoint sh acces -c \
      'tailscaled --tun=userspace-networking --statedir=/var/lib/tailscale --socket=/tmp/s >/tmp/d.log 2>&1 & sleep 3; tailscale --socket=/tmp/s up --hostname="$TS_HOSTNAME" --timeout=15m; s=$?; kill %1; exit $s' >/dev/null
    lien=""; for _ in $(seq 30); do
      lien="$(docker logs cockpit-tailscale-connexion 2>&1 | grep -oE 'https://login\.tailscale\.com/a/[A-Za-z0-9]+' | tail -1 || true)"
      [ -n "$lien" ] && break; sleep 1
    done
    echo "  Tailscale           : à relier à TON réseau, une seule fois ; ouvre ce lien toi-même (15 min) :"
    echo "                        ${lien:-(lien introuvable : docker logs cockpit-tailscale-connexion)}"
    docker wait cockpit-tailscale-connexion >/dev/null 2>&1 || true
    "${COMPOSE[@]}" "${TS[@]}" up -d acces
    for _ in $(seq 30); do relie && break; sleep 1; done
  fi
  if relie; then
    echo "  Tailscale           : relié ; https://${COCKPIT_TS_NOM:-foyer}.<ton réseau>.ts.net/ depuis tes appareils"
    echo "                        (MagicDNS et certificats HTTPS activés dans l'administration Tailscale)"
  else
    arret "Tailscale n'est pas relié (docker logs du service acces)"
  fi
fi
echo "  instances déclarées : $agents (arrêtées ; un signal routé en démarre une)"
echo "  arrêter             : bash pilote/ui/cockpit/lancer.sh --arreter"
