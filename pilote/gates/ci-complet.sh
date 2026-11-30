#!/usr/bin/env bash
# Condition de sortie de la phase 3 du rétrofit, et de toute livraison (#25) : le projet a une
# entrée unique, `bash harness/ci.sh`, qui rejoue TOUS ses gates bloquants. Contrôle statique,
# sans rien exécuter (exit 0 = 🟢, ≠0 = 🔴) :
#
#   1. harness/ci.sh existe et s'arrête au premier rouge (`set -e`) ;
#   2. chaque gate du tableau de l'AGENTS.md du projet (lignes « | `nom` … | `bash harness/x.sh` … | »)
#      est appelé par harness/ci.sh, sauf :
#        - `doc-vivante`, non bloquant par contrat (pilote/gates/README.md) ;
#        - une ligne qui se déclare elle-même « hors `ci.sh` » (et dit donc pourquoi) ;
#        - la ligne **tous**, qui est ci.sh lui-même.
#
# Usage : bash pilote/gates/ci-complet.sh <racine du projet>   (défaut : le répertoire courant)
#
# Ce contrôle dit que ci.sh est complet, pas qu'il est vert : le vert, c'est `bash harness/ci.sh`
# lui-même, joué en local comme en CI hébergée (mêmes commandes). Quand la CI hébergée manque,
# ce vert local, rattaché au commit, suffit à arbitrer une promotion (rôle arbitre-de-promotion).
set -uo pipefail
RACINE="${1:-.}"
CI="$RACINE/harness/ci.sh"
AGENTS="$RACINE/AGENTS.md"
rouge() { echo "ci-complet: 🔴 $*"; exit 1; }

[ -f "$CI" ] || rouge "harness/ci.sh absent : aucune entrée unique ne rejoue les gates."
grep -E '^[[:space:]]*set[[:space:]]+-[a-z]*e' "$CI" >/dev/null \
  || rouge "harness/ci.sh ne s'arrête pas au premier rouge (set -e absent)."
[ -f "$AGENTS" ] || rouge "AGENTS.md absent : les gates du projet ne sont déclarés nulle part."

# Les appels en commentaire ne comptent pas.
APPELS="$(grep -vE '^[[:space:]]*#' "$CI")"
manquants=()
lignes=0
exceptes=0
while IFS= read -r ligne; do
  case "$ligne" in *'**tous**'*) continue ;; esac
  nom="$(printf '%s' "$ligne" | sed -n 's/^| *`\([^`]*\)`.*/\1/p')"
  script="$(printf '%s' "$ligne" | grep -o 'bash harness/[A-Za-z0-9_./-]*\.sh' | head -1 | sed 's/^bash //')"
  [ -n "$script" ] || continue
  lignes=$((lignes + 1))
  case "$nom" in doc-vivante) exceptes=$((exceptes + 1)); continue ;; esac
  case "$ligne" in *'hors `ci.sh`'*) exceptes=$((exceptes + 1)); continue ;; esac
  printf '%s\n' "$APPELS" | grep -F "$script" >/dev/null || manquants+=("${nom:-?} ($script)")
done < <(grep -E '^\| .*`bash harness/' "$AGENTS")

[ "$lignes" -gt 0 ] || rouge "AGENTS.md ne déclare aucun gate sous la forme « | \`nom\` | \`bash harness/x.sh\` | »."
if [ "${#manquants[@]}" -gt 0 ]; then
  printf '  ✗ %s\n' "${manquants[@]}"
  rouge "harness/ci.sh n'appelle pas ces gates déclarés dans AGENTS.md (les y ajouter, ou dire « hors \`ci.sh\` » et pourquoi)."
fi
echo "ci-complet: 🟢 harness/ci.sh rejoue les $((lignes - exceptes)) gate(s) bloquant(s) déclaré(s) dans AGENTS.md ($exceptes excepté(s) : doc-vivante, « hors ci.sh »)."
