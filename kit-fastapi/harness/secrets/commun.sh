#!/usr/bin/env bash
# Socle commun des outils de secrets (cle-maitresse.sh, coffre-serveur.sh) : à sourcer.
#
# Variables lues : KIT_PROJET (racine du projet, défaut : le kit), CLE_MAITRESSE_FICHIER,
# CLE_MAITRESSE_DESTINATAIRES, OPENBAO_CLE, SOPS_AGE_KEY_FILE (identité d'un détenteur, en clair
# ou protégée par phrase de passe), OPENBAO_ADDR, OPENBAO_JETON.
ROOT="${KIT_PROJET:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
OUTILS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$OUTILS_DIR/../ensure-images.sh"; ensure_secrets_image

SECRET="${CLE_MAITRESSE_FICHIER:-secrets/cle-maitresse.sops.yaml}"
DESTINATAIRES="${CLE_MAITRESSE_DESTINATAIRES:-secrets/destinataires-age.txt}"
NOM_CLE="${OPENBAO_CLE:-kit-fastapi}"
PREFIXE="${PREFIXE:-secrets}"
# Variables supplémentaires transmises au conteneur (noms seulement, jamais de valeur en argument).
OUTILS_ENV=(${OUTILS_ENV[@]+"${OUTILS_ENV[@]}"})

refus() { echo "[$PREFIXE] $*" >&2; exit 1; }

destinataires() {
  [ -f "$ROOT/$DESTINATAIRES" ] || refus "$DESTINATAIRES manquant (clés age publiques des détenteurs)"
  # Des clés jetables (cles-temporaires.sh) ne chiffrent jamais un fichier destiné au dépôt.
  if grep -qi 'temporaire' "$ROOT/$DESTINATAIRES"; then
    case "$DESTINATAIRES $SECRET ${DESCELLEMENT:-}" in
      secrets/*|*" secrets/"*) refus "clés age temporaires : jamais vers secrets/ (versionné) ; les quatre clés de production d'abord" ;;
    esac
  fi
  local liste
  liste=$(sed 's/#.*//' "$ROOT/$DESTINATAIRES" | tr -d ' \t' | grep -E '^age1[0-9a-z]{58}$' | sort -u | paste -sd, -)
  [ "$(tr ',' '\n' <<<"$liste" | grep -c .)" -ge 2 ] || refus "au moins deux clés age distinctes sont exigées dans $DESTINATAIRES"
  echo "$liste"
}

# Conteneur des outils : projet monté, tmpfs pour le clair, réseau de l'hôte pour joindre OpenBao.
outils() {
  local vols=(-v "$ROOT":/travail -v "$OUTILS_DIR":/outils:ro)
  local tty=() extra=() n
  for n in ${OUTILS_ENV[@]+"${OUTILS_ENV[@]}"}; do extra+=(-e "$n"); done
  if [ -n "${SOPS_AGE_KEY_FILE:-}" ]; then
    [ -r "$SOPS_AGE_KEY_FILE" ] || refus "SOPS_AGE_KEY_FILE illisible"
    vols+=(-v "$SOPS_AGE_KEY_FILE":/identite/age.txt:ro)
    if head -c 64 "$SOPS_AGE_KEY_FILE" | grep -aqE 'age-encryption\.org/v1|BEGIN AGE ENCRYPTED FILE'; then
      # Identité protégée par phrase de passe (age -p, ADR-002) : age la demande une fois au
      # terminal et la déchiffre sur le tmpfs du conteneur, détruit avec lui.
      [ -t 0 ] || refus "identité age protégée : lancer depuis un terminal (la phrase de passe est demandée)"
      tty=(-t)
      vols+=(-e IDENTITE_PROTEGEE=1)
    else
      vols+=(-e SOPS_AGE_KEY_FILE=/identite/age.txt)
    fi
  fi
  docker run --rm -i "${tty[@]}" --network host --tmpfs /clair:rw,size=1m,mode=1777 "${vols[@]}" \
    -e OPENBAO_ADDR -e OPENBAO_JETON -e NOM_CLE="$NOM_CLE" -e SECRET="$SECRET" \
    "${extra[@]}" \
    todo-kit-secrets:local bash -c '
      set -euo pipefail
      if [ -n "${IDENTITE_PROTEGEE:-}" ]; then
        (umask 077; age -d -o /clair/identite.txt /identite/age.txt) || { echo "[secrets] phrase de passe refusée" >&2; exit 1; }
        export SOPS_AGE_KEY_FILE=/clair/identite.txt
      fi
      exec "$@"' _ "$@"
}

