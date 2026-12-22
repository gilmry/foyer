#!/usr/bin/env bash
# Clés age TEMPORAIRES pour les tests et le développement local, en attendant les quatre clés de
# production des détenteurs (ADR-002 : deux détenteurs, deux identités de secours chacun).
#
#   cles-temporaires.sh [dossier]     défaut : .secrets/age-temporaire (jamais versionné)
#
# Crée quatre identités (a1, a2 pour le détenteur A ; b1, b2 pour le détenteur B) et un fichier
# de destinataires marqué « temporaire ». Puis affiche les variables à exporter pour que
# cle-maitresse.sh et coffre-serveur.sh écrivent leurs fichiers SOPS dans ce dossier, jamais dans
# secrets/ : une clé maîtresse chiffrée pour des clés jetables ne doit pas pouvoir être committée.
# commun.sh refuse d'ailleurs des destinataires temporaires placés dans secrets/.
set -euo pipefail
ROOT="${KIT_PROJET:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
source "$(dirname "${BASH_SOURCE[0]}")/../ensure-images.sh"; ensure_secrets_image
DOSSIER="${1:-.secrets/age-temporaire}"
case "$DOSSIER" in /*) CIBLE="$DOSSIER" ;; *) CIBLE="$ROOT/$DOSSIER" ;; esac
case "$CIBLE/" in "$ROOT/secrets/"*) echo "[cles-temporaires] refus : pas dans secrets/ (versionné)" >&2; exit 1 ;; esac
[ -e "$CIBLE/destinataires-age.txt" ] && { echo "[cles-temporaires] $DOSSIER existe déjà : rien n'est écrasé" >&2; exit 1; }

mkdir -p "$CIBLE"; chmod 700 "$CIBLE"
{
  echo "# TEMPORAIRE — clés jetables de test, jamais pour la production (ADR-002)"
  for id in a1 a2 b1 b2; do
    (umask 077; docker run --rm todo-kit-secrets:local age-keygen 2>/dev/null > "$CIBLE/$id.txt")
    echo "$(grep -o 'age1[0-9a-z]*' "$CIBLE/$id.txt" | head -1) # temporaire, détenteur ${id:0:1} n°${id:1:1}"
  done
} > "$CIBLE/destinataires-age.txt"

echo "[cles-temporaires] quatre identités jetables dans $DOSSIER (a1 a2 : détenteur A ; b1 b2 : détenteur B)" >&2
cat <<EOF
export CLE_MAITRESSE_DESTINATAIRES=$DOSSIER/destinataires-age.txt
export CLE_MAITRESSE_FICHIER=$DOSSIER/cle-maitresse.sops.yaml
export DESCELLEMENT_FICHIER=$DOSSIER/descellement.sops.yaml
export SOPS_AGE_KEY_FILE=$CIBLE/a1.txt
EOF
