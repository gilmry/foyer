#!/usr/bin/env bash
# Clé maîtresse du chiffrement par personne, **versionnée dans le dépôt**, chiffrée par SOPS pour
# au moins deux clés age. Si le cluster OpenBao est perdu, le dépôt et l'une des deux clés age
# suffisent à le reconstruire : un OpenBao vide, `importer`, et toutes les clés des personnes
# enveloppées avant la panne se désenveloppent de nouveau.
#
#   cle-maitresse.sh creer     — engendre la version 1 et la clé d'index (refuse d'écraser)
#   cle-maitresse.sh ajouter-index — rétrofit : ajoute la clé d'index à un fichier qui n'en a pas
#   cle-maitresse.sh tourner   — ajoute une version (compromission) ; à importer ensuite
#   cle-maitresse.sh importer  — importe toutes les versions dans le transit d'OpenBao (BYOK)
#   cle-maitresse.sh verifier  — sans rien déchiffrer : au moins deux destinataires age distincts
#
# Le même fichier porte la **clé d'index aveugle** (`index`, HMAC-SHA256 du courriel, ADR-002,
# point 11), importée sous `<nom>-index` en type hmac. Elle ne tourne pas : un nouvel index
# demanderait de déchiffrer tous les courriels ; une compromission se traite par `accounts
# renew-keys`, qui rend les courriels volés illisibles, l'index seul ne livrant rien.
#
# Fichiers (chemins relatifs à la racine du projet) :
#   secrets/cle-maitresse.sops.yaml   le secret chiffré, à committer ;
#   secrets/destinataires-age.txt     les clés age **publiques** des détenteurs (une par ligne,
#                                     `# rôle` en commentaire), à committer ; ADR-002 : deux
#                                     détenteurs, deux identités de secours chacun.
# Pour déchiffrer (tourner, importer) : SOPS_AGE_KEY_FILE = l'identité age d'un détenteur, hors
# du dépôt (clé USB chiffrée, ADR-002). Pour importer : OPENBAO_ADDR et OPENBAO_JETON (amorçage).
#
# Rien ne s'installe sur le poste : tout passe par l'image todo-kit-secrets:local. La clé en clair
# ne touche jamais le disque : elle vit sur un tmpfs du conteneur, détruit avec lui.
set -euo pipefail
PREFIXE=cle-maitresse
source "$(dirname "${BASH_SOURCE[0]}")/commun.sh"
action="${1:-}"

case "$action" in
  creer)
    [ -e "$ROOT/$SECRET" ] && refus "$SECRET existe déjà : on n'écrase jamais une clé maîtresse (voir « tourner »)"
    liste=$(destinataires)
    mkdir -p "$(dirname "$ROOT/$SECRET")"
    outils bash -c '
      set -euo pipefail; umask 077
      printf "# Clé maîtresse du transit OpenBao. Ne jamais déchiffrer hors d un tmpfs.\ncle: %s\nindex: %s\nversions:\n  - version: 1\n    octets: %s\n" \
        "$NOM_CLE" "$(head -c 32 /dev/urandom | base64 -w0)" "$(head -c 32 /dev/urandom | base64 -w0)" > /clair/c.yaml
      sops encrypt --age "$1" --encrypted-regex "^(octets|index)$" --input-type yaml --output-type yaml /clair/c.yaml' _ "$liste" \
      > "$ROOT/$SECRET.tmp"
    mv "$ROOT/$SECRET.tmp" "$ROOT/$SECRET"
    echo "[cle-maitresse] $SECRET créé (v1 et clé d'index), chiffré pour $(tr ',' '\n' <<<"$liste" | wc -l) destinataires — à committer"
    ;;
  tourner)
    [ -f "$ROOT/$SECRET" ] || refus "$SECRET introuvable"
    [ -n "${SOPS_AGE_KEY_FILE:-}" ] || refus "SOPS_AGE_KEY_FILE requis pour déchiffrer"
    liste=$(destinataires)
    outils bash -c '
      set -euo pipefail; umask 077
      sops decrypt "/travail/$SECRET" > /clair/c.yaml
      # SOPS réindente en sortie : on reprend l indentation des versions existantes.
      ind=$(grep -m1 -oE "^ *- version:" /clair/c.yaml | sed "s/- version://")
      n=$(grep -cE "^ *- version:" /clair/c.yaml)
      printf "%s- version: %s\n%s  octets: %s\n" "$ind" "$((n + 1))" "$ind" "$(head -c 32 /dev/urandom | base64 -w0)" >> /clair/c.yaml
      sops encrypt --age "$1" --encrypted-regex "^(octets|index)$" --input-type yaml --output-type yaml /clair/c.yaml > "/travail/$SECRET.tmp"' _ "$liste"
    mv "$ROOT/$SECRET.tmp" "$ROOT/$SECRET"
    echo "[cle-maitresse] nouvelle version ajoutée à $SECRET — committer, puis « importer » (mode dev) ou « coffre-serveur.sh importer » (mode serveur), puis « accounts rewrap »"
    ;;
  ajouter-index)
    [ -f "$ROOT/$SECRET" ] || refus "$SECRET introuvable"
    [ -n "${SOPS_AGE_KEY_FILE:-}" ] || refus "SOPS_AGE_KEY_FILE requis pour déchiffrer"
    grep -qE '^index:' "$ROOT/$SECRET" && refus "$SECRET a déjà une clé d'index : elle ne se remplace pas"
    liste=$(destinataires)
    outils bash -c '
      set -euo pipefail; umask 077
      sops decrypt "/travail/$SECRET" > /clair/c.yaml
      sed -i "/^cle:/a index: $(head -c 32 /dev/urandom | base64 -w0)" /clair/c.yaml
      sops encrypt --age "$1" --encrypted-regex "^(octets|index)$" --input-type yaml --output-type yaml /clair/c.yaml > "/travail/$SECRET.tmp"' _ "$liste"
    mv "$ROOT/$SECRET.tmp" "$ROOT/$SECRET"
    echo "[cle-maitresse] clé d'index ajoutée à $SECRET — committer, importer, puis « accounts protect-existing »"
    ;;
  importer)
    [ -f "$ROOT/$SECRET" ] || refus "$SECRET introuvable"
    [ -n "${SOPS_AGE_KEY_FILE:-}" ] || refus "SOPS_AGE_KEY_FILE requis pour déchiffrer"
    [ -n "${OPENBAO_ADDR:-}" ] && [ -n "${OPENBAO_JETON:-}" ] || refus "OPENBAO_ADDR et OPENBAO_JETON requis (OpenBao en mode serveur : coffre-serveur.sh importer)"
    outils bash -c 'set -euo pipefail; sops decrypt "/travail/$SECRET" | python3 -I /outils/importer-cle.py'
    ;;
  verifier)
    [ -f "$ROOT/$SECRET" ] || refus "$SECRET introuvable"
    n=$(grep -E '^\s+(- )?recipient: age1' "$ROOT/$SECRET" | sed 's/.*recipient: //' | sort -u | wc -l)
    [ "$n" -ge 2 ] || refus "$SECRET n'est ouvrable que par $n clé age (deux au moins)"
    grep -q 'ENC\[' "$ROOT/$SECRET" || refus "$SECRET ne contient aucune valeur chiffrée"
    if grep -E '^\s*(octets|index):' "$ROOT/$SECRET" | grep -vq 'ENC\['; then refus "$SECRET contient une clé en clair"; fi
    grep -qE '^index:' "$ROOT/$SECRET" || echo "[cle-maitresse] attention : pas de clé d'index (courriels en clair) — « ajouter-index »" >&2
    echo "[cle-maitresse] $SECRET : $n destinataires age, aucune clé en clair"
    ;;
  *) echo "usage : cle-maitresse.sh creer|ajouter-index|tourner|importer|verifier" >&2; exit 2 ;;
esac
