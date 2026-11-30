#!/usr/bin/env bash
# Gate `architecture` : le sens des dépendances entre couches (exit 0 = 🟢, ≠0 = 🔴). Pur (grep).
# Complète le H1 de verify.sh, qui ne regarde que les crates d'infrastructure.
#
#   A1  domain/       ne dépend d'aucune autre couche du crate (application, adapter, http)
#   A2  application/  ne dépend ni des adaptateurs ni de HTTP
#   A3  adapter/      ne dépend pas de HTTP
#   A4  http/         ne dépend pas des adaptateurs : une route appelle un cas d'usage par un port,
#                     la composition (choix des adaptateurs) vit hors de la couche HTTP
#   A5  chaque cas d'usage (src/application/<nom>.rs) a un test : #[cfg(test)] dans le fichier,
#       ou tests/<nom>.rs
#
# Cliquet : les écarts qui existaient quand la règle est née sont listés, avec leur motif, dans
# harness/architecture-ecarts.txt. Tout écart absent de cette liste rend le gate rouge. Un écart
# corrigé se retire de la liste ; on n'y ajoute jamais rien sans décision tracée (ADR du kit).
# Limites nommées : `super::` n'est pas suivi ; un chemin construit par macro non plus.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
ECARTS=harness/architecture-ecarts.txt

# Références « crate::<couche>[::<module>] » d'un fichier, commentaires retirés, y compris dans les
# imports groupés (use crate::{adapter::x, domain::y}).
references() {
  sed 's://.*::' "$1" | tr '\n' ' ' \
    | grep -oE 'crate::(\{[^}]*\}|[a-z_]+(::[a-z_]+)?)' \
    | sed -E 's/^crate::\{(.*)\}$/\1/' | tr ',' '\n' | sed -E 's/^[[:space:]]*(crate::)?//' \
    | grep -oE '^[a-z_]+(::[a-z_]+)?' | sort -u
}

constats=()
regle() {  # code, dossier, couches interdites (regex)
  local code="$1" dossier="$2" interdit="$3" f r
  while IFS= read -r -d '' f; do
    while IFS= read -r r; do
      if [[ "$r" =~ ^($interdit)(::|$) ]]; then constats+=("$code $f crate::$r"); fi
    done < <(references "$f")
  done < <(find "$dossier" -name '*.rs' -print0 2>/dev/null)
}
regle A1 src/domain 'application|adapter|http'
regle A2 src/application 'adapter|http'
regle A3 src/adapter 'http'
regle A4 src/http 'adapter'

for f in src/application/*.rs; do
  nom="$(basename "$f" .rs)"; [ "$nom" = mod ] && continue
  grep -q '#\[cfg(test)\]' "$f" || [ -f "tests/$nom.rs" ] || constats+=("A5 $f sans test")
done

# Comparaisons en tableaux associatifs, sans pipeline (cf. l'en-tête de verify.sh sur grep -q).
declare -A connu=() constate=()
if [ -f "$ECARTS" ]; then
  while IFS= read -r ligne; do
    ligne="${ligne%%#*}"; ligne="${ligne%"${ligne##*[![:space:]]}"}"
    [ -n "$ligne" ] && connu["$ligne"]=1
  done < "$ECARTS"
fi
fail=0
for c in "${constats[@]}"; do
  constate["$c"]=1
  [ -n "${connu[$c]:-}" ] || { echo "  ✗ $c"; fail=1; }
done
# Un écart listé qui a disparu : bonne nouvelle, la liste doit le perdre aussi.
for c in "${!connu[@]}"; do
  [ -n "${constate[$c]:-}" ] || echo "  ↺ écart corrigé, à retirer de $ECARTS : $c"
done

if [ "$fail" = 0 ]; then
  echo "architecture: 🟢 sens des dépendances respecté (${#constats[@]} écart(s) hérité(s), listé(s))."
else
  echo "architecture: 🔴 dépendance contraire au sens des couches (règles en tête de harness/architecture.sh)."
fi
exit "$fail"
