#!/usr/bin/env bash
# Lance l'atelier de retouche UX du kit-php, puis donne l'adresse de la page de pilotage.
#
#   bash atelier/lancer.sh              démarre la retouche UX : base et back réels (construit les
#                                       images à la première fois)
#   bash atelier/lancer.sh --maquette   démarre la maquette cliquable : front seul, sur l'API simulée
#                                       depuis le contrat (ni base, ni back)
#   bash atelier/lancer.sh --arreter    arrête, garde la base
#   bash atelier/lancer.sh --nettoyer   arrête et rend le disque : volumes (base, vendor, var,
#                                       node_modules) et images de l'atelier
#
# Secrets : atelier/secrets.sops.env (chiffré par SOPS et age, voir secrets.env.example). Il est
# déchiffré en mémoire au lancement, jamais écrit en clair. sops vient du poste s'il y est, sinon
# d'une image construite depuis l'atelier de kit-actix (même outil, même version).
# Sans fichier de secrets, TTYD_USER et TTYD_PASS doivent être dans l'environnement ; l'agent
# demandera alors « /login » à chaque démarrage, puisque rien n'est gardé sur disque.
set -euo pipefail
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT="$(cd "$ICI/.." && pwd)"
cd "$KIT"
COMPOSE=(docker compose -f atelier/compose.yml)
TOUS=(env COMPOSE_PROFILES=complet,maquette docker compose -f atelier/compose.yml)
arret() { echo "atelier : $*" >&2; exit 1; }

command -v docker >/dev/null || arret "docker introuvable"
docker compose version >/dev/null 2>&1 || arret "docker compose introuvable"

# Arrêter n'a besoin d'aucun secret, mais compose interpole TOUTE la composition avant `down` et
# refuse une variable obligatoire absente : on lui donne des valeurs de remplissage (jamais des
# secrets, elles ne démarrent rien). Défaut corrigé le 2026-12-22 : `--arreter` et `--nettoyer`
# échouaient sur ATELIER_KIT_SECRET quand l'atelier n'était pas lancé depuis ce shell.
ARRET=(env ATELIER_KIT_SECRET="${ATELIER_KIT_SECRET:-arret}" ATELIER_TODO_MFA_KEY="${ATELIER_TODO_MFA_KEY:-arret}"
  TTYD_USER="${TTYD_USER:-arret}" TTYD_PASS="${TTYD_PASS:-arret}" "${TOUS[@]}")

case "${1:-}" in
  --arreter)  "${ARRET[@]}" down; exit 0 ;;
  --nettoyer) "${ARRET[@]}" down -v --rmi local; exit 0 ;;
  --maquette)
    # Changer de mode : on arrête l'autre profil, pour ne pas laisser un back tourner pour rien.
    "${ARRET[@]}" stop base back >/dev/null 2>&1 || true
    export COMPOSE_PROFILES=maquette ATELIER_MODE=maquette ATELIER_API=http://simulation:4010 ;;
  "")
    "${ARRET[@]}" stop simulation >/dev/null 2>&1 || true
    export COMPOSE_PROFILES=complet ATELIER_MODE=complet ATELIER_API=http://back:8080 ;;
  *) arret "option inconnue : $1 (--maquette, --arreter ou --nettoyer)" ;;
esac

# Le cœur Foyer (commandes /foyer-*, sous-agents, skills) : le dépôt parent si le kit y vit encore,
# sinon le dépôt voisin ../foyer, sinon FOYER_DEPOT. Sans lui, l'atelier marche, pas le pilote.
if [ -z "${FOYER_DEPOT:-}" ]; then
  for candidat in "$KIT/.." "$KIT/../foyer"; do
    [ -f "$candidat/pilote/BOOTSTRAP.md" ] && { FOYER_DEPOT="$(cd "$candidat" && pwd)"; break; }
  done
fi
if [ -n "${FOYER_DEPOT:-}" ] && [ -f "$FOYER_DEPOT/pilote/BOOTSTRAP.md" ]; then
  export FOYER_DEPOT
else
  unset FOYER_DEPOT
  echo "atelier : dépôt Foyer introuvable (FOYER_DEPOT) ; les commandes /foyer-* ne serviront pas." >&2
fi

# Le voyant écrit ici ; créé par le poste pour qu'il appartienne à l'utilisateur, pas à root.
# vendor/ et var/ : points de montage des volumes du back (le code, lui, est monté en lecture seule).
mkdir -p atelier/etat vendor var
# Secret de l'instance de l'atelier, tiré à chaque lancement, jamais écrit : ni constante dans la
# composition, ni fichier (les sessions d'une session d'atelier ne survivent pas à son arrêt).
export ATELIER_KIT_SECRET="${ATELIER_KIT_SECRET:-$(openssl rand -hex 32)}"
export ATELIER_TODO_MFA_KEY="${ATELIER_TODO_MFA_KEY:-$(openssl rand -hex 32)}"
# Nouvelle session de retouche : le service garde repose l'empreinte d'entrée du contrat et du
# domaine (harness/perimetre.sh) ; ce qui y changera ensuite sera un arbitrage.
rm -f atelier/etat/perimetre-base.txt

# Rien ne se committe en rouge : hook pre-commit du kit (gates verify et architecture). Posé
# seulement quand le kit est la racine de son dépôt (projet dérivé), jamais dans un dépôt parent.
if racine="$(git rev-parse --show-toplevel 2>/dev/null)" && [ "$racine" = "$KIT" ]; then
  [ "$(git config core.hooksPath || true)" = harness/hooks ] || {
    git config core.hooksPath harness/hooks
    echo "atelier : hook pre-commit posé (core.hooksPath=harness/hooks)." >&2
  }
fi

SECRETS=atelier/secrets.sops.env
if [ -f "$SECRETS" ]; then
  if command -v sops >/dev/null; then
    dechiffrer() { sops decrypt --output-type dotenv "$SECRETS"; }
  else
    SOPS_IMAGE="${SOPS_IMAGE:-todo-kit-secrets:local}"
    docker image inspect "$SOPS_IMAGE" >/dev/null 2>&1 \
      || arret "sops introuvable : l'installer, ou construire $SOPS_IMAGE (kit-actix : harness/secrets/Dockerfile)"
    CLE="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
    [ -f "$CLE" ] || arret "clé age introuvable ($CLE) ; la désigner par SOPS_AGE_KEY_FILE"
    dechiffrer() {
      docker run --rm -v "$CLE:/cle:ro" -v "$KIT/atelier:/atelier:ro" -e SOPS_AGE_KEY_FILE=/cle \
        "$SOPS_IMAGE" sops decrypt --output-type dotenv "/atelier/secrets.sops.env"
    }
  fi
  # Lecture par substitution de processus : le clair passe en mémoire, jamais par un fichier.
  set -a
  # shellcheck disable=SC1090
  source <(dechiffrer)
  set +a
else
  [ -n "${TTYD_USER:-}" ] && [ -n "${TTYD_PASS:-}" ] \
    || arret "$SECRETS absent : le créer (voir atelier/secrets.env.example), ou exporter TTYD_USER et TTYD_PASS"
  echo "atelier : pas de $SECRETS ; l'agent demandera « /login » dans le terminal." >&2
fi

"${COMPOSE[@]}" up --build -d
echo ""
if [ "$ATELIER_MODE" = maquette ]; then
  echo "Maquette prête : l'îlot sur l'API simulée depuis openapi/ (exemples du contrat, sans état) :"
else
  echo "Atelier prêt :"
fi
echo "  page de pilotage  http://127.0.0.1:${ATELIER_PORT:-3002}/?port-app=${ATELIER_PORT_APP:-4323}"
echo "  application seule http://127.0.0.1:${ATELIER_PORT_APP:-4323}/"
echo "  arrêter           bash atelier/lancer.sh --arreter"
echo "  rendre le disque  bash atelier/lancer.sh --nettoyer"
