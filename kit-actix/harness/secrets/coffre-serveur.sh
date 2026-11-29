#!/usr/bin/env bash
# OpenBao en mode serveur (pas le mode dev) : amorçage, descellement, accès de l'application.
#
#   coffre-serveur.sh amorcer       stockage vide → initialisé, descellé, clé maîtresse du dépôt
#                                   importée, AppRole de l'application créé, jeton racine révoqué ;
#   coffre-serveur.sh reconstruire  perte du cluster : OpenBao neuf, amorcé depuis le dépôt (clé
#                                   maîtresse toutes versions, clé d'index) avec une seule clé age ;
#                                   l'ancienne clé de descellement est archivée, pas écrasée ;
#   coffre-serveur.sh desceller     après un redémarrage (OpenBao redémarre scellé) ;
#   coffre-serveur.sh nouvel-acces  nouveau secret AppRole (rotation, ou après une coupure) ;
#   coffre-serveur.sh couper-acces  compromission, étape 1 (ADR-002, point 6.1) : l'application
#                                   ne peut plus rien désenvelopper ; tout répond 503 en moins du
#                                   TTL du cache.
#   coffre-serveur.sh importer      après « cle-maitresse.sh tourner » : versions nouvelles du dépôt
#                                   importées, politique de l'application mise à jour ;
#   coffre-serveur.sh relever-version N
#                                   après « accounts rewrap » (qui donne N) : les versions < N ne
#                                   déchiffrent plus (ADR-002, point 6.2). À rejouer après une
#                                   restauration (un OpenBao restauré repart sans minimum).
#
# Fichiers (relatifs à la racine du projet) :
#   secrets/descellement.sops.yaml   clé de descellement, chiffrée par SOPS pour les détenteurs
#                                    (mêmes destinataires que la clé maîtresse) — à committer ;
#   .secrets/openbao-app.env         OPENBAO_ROLE_ID et OPENBAO_SECRET_ID de l'application,
#                                    mode 600, **jamais committé** (.gitignore) ; à reporter dans
#                                    l'environnement du serveur d'application.
# Il faut : OPENBAO_ADDR, SOPS_AGE_KEY_FILE (identité d'un détenteur). Aucun jeton : le jeton
# racine n'existe que le temps d'une opération, régénéré depuis la clé de descellement.
set -euo pipefail
PREFIXE=coffre-serveur
DESCELLEMENT="${DESCELLEMENT_FICHIER:-secrets/descellement.sops.yaml}"
ACCES="${ACCES_FICHIER:-.secrets/openbao-app.env}"
export DESCELLEMENT ACCES ROLE_TOKEN_TTL="${ROLE_TOKEN_TTL:-1h}"
OUTILS_ENV=(DESCELLEMENT ACCES ROLE_TOKEN_TTL DESTINATAIRES_AGE)
source "$(dirname "${BASH_SOURCE[0]}")/commun.sh"
action="${1:-}"

[ -n "${OPENBAO_ADDR:-}" ] || refus "OPENBAO_ADDR requis"
[ -n "${SOPS_AGE_KEY_FILE:-}" ] || refus "SOPS_AGE_KEY_FILE requis (identité d'un détenteur)"
unset OPENBAO_JETON
case "$action" in
  amorcer|reconstruire)
    [ -f "$ROOT/$SECRET" ] || refus "$SECRET introuvable : « cle-maitresse.sh creer » d'abord"
    DESTINATAIRES_AGE=$(destinataires); export DESTINATAIRES_AGE
    mkdir -p "$ROOT/$(dirname "$DESCELLEMENT")" "$ROOT/$(dirname "$ACCES")"
    ;;
  importer|relever-version)
    [ -f "$ROOT/$SECRET" ] || refus "$SECRET introuvable"
    [ -f "$ROOT/$DESCELLEMENT" ] || refus "$DESCELLEMENT introuvable"
    [ "$action" = importer ] || [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || refus "relever-version N : N = la version minimale donnée par « accounts rewrap »"
    ;;
  desceller|nouvel-acces|couper-acces)
    [ -f "$ROOT/$DESCELLEMENT" ] || refus "$DESCELLEMENT introuvable"
    [ "$action" = desceller ] || mkdir -p "$ROOT/$(dirname "$ACCES")"
    ;;
  *) echo "usage : coffre-serveur.sh amorcer|reconstruire|desceller|nouvel-acces|couper-acces|importer|relever-version N" >&2; exit 2 ;;
esac
outils python3 -I /outils/operateur.py "$action" ${2:+"$2"}
