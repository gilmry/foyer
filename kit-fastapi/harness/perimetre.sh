#!/usr/bin/env bash
# Périmètre de la retouche UX dans l'atelier (skills/retouche-ux.md du dépôt Foyer).
# L'atelier retouche l'îlot ; il ne change ni le contrat, ni le domaine, ni l'application, ni les
# migrations. Toucher l'une de ces zones est un ARBITRAGE : on rédige une demande de changement de
# domaine (docs/demandes-domaine/), qui repart en conception.
#
#   bash harness/perimetre.sh --base     écrit l'empreinte d'entrée en atelier (atelier/etat/)
#   bash harness/perimetre.sh            liste ce qui a changé dans les zones depuis cette entrée ;
#                                        exit 0 = dans le périmètre, 1 = arbitrage
#   … | bash harness/perimetre.sh --filtre   garde, d'une liste de chemins lue sur l'entrée, ceux
#                                        qui tombent dans les zones (sert au hook pre-commit)
#
# Sans git : l'atelier monte le kit seul, souvent sans son .git. L'empreinte d'entrée est posée
# par le service garde au démarrage de la session (atelier/lancer.sh l'efface à chaque lancement).
# L'agent ne peut pas la réécrire : atelier/etat/ lui est monté en lecture seule.
# Sans empreinte d'entrée, il n'y a pas de session d'atelier : exit 0.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
ZONES=(openapi app/domain app/application database/migrations)
BASE="${PERIMETRE_BASE:-atelier/etat/perimetre-base.txt}"

# Le bytecode Python n'est pas du code : un __pycache__ né d'un import passerait pour un ajout.
empreinte() { find "${ZONES[@]}" -type f -not -path '*/__pycache__/*' -not -name '*.pyc' -print0 2>/dev/null \
  | sort -z | xargs -0 -r sha256sum; }

case "${1:-}" in
  --base)
    empreinte > "$BASE.tmp" && mv -f "$BASE.tmp" "$BASE"
    exit 0 ;;
  --filtre)
    motif="^($(IFS='|'; echo "${ZONES[*]}"))/"
    while IFS= read -r chemin; do [[ "$chemin" =~ $motif ]] && echo "$chemin"; done
    exit 0 ;;
  "") ;;
  *) echo "perimetre: option inconnue : $1" >&2; exit 2 ;;
esac

[ -f "$BASE" ] || { echo "perimetre: pas de session d'atelier (aucune empreinte d'entrée)."; exit 0; }

# Comparaison en tableaux associatifs (cf. l'en-tête de verify.sh sur grep -q et pipefail).
declare -A avant=() apres=()
while read -r somme chemin; do avant["$chemin"]="$somme"; done < "$BASE"
while read -r somme chemin; do apres["$chemin"]="$somme"; done < <(empreinte)
touches=()
for c in "${!apres[@]}"; do
  if [ -z "${avant[$c]:-}" ]; then touches+=("ajouté   $c")
  elif [ "${avant[$c]}" != "${apres[$c]}" ]; then touches+=("modifié  $c"); fi
done
for c in "${!avant[@]}"; do [ -n "${apres[$c]:-}" ] || touches+=("supprimé $c"); done

if [ "${#touches[@]}" = 0 ]; then
  echo "perimetre: 🟢 la retouche reste dans l'îlot (contrat, domaine, application et migrations intacts)."
  exit 0
fi
printf '  ✗ %s\n' "${touches[@]}" | sort -k3
echo "perimetre: ⚖ arbitrage : la retouche touche le contrat, le domaine, l'application ou les migrations ;"
echo "  remettre ces fichiers dans leur état d'entrée, et rédiger une demande de changement de"
echo "  domaine dans docs/demandes-domaine/ (modèle : docs/demandes-domaine/MODELE.md)."
exit 1
