#!/usr/bin/env bash
# Témoins du gate `sast` : le passage RÉEL d'Opengrep, avec les règles et les options du gate
# (skills/gates.md : un gate au plancher prouve qu'il rougit, et pour la bonne raison).
#   1. témoins : `bash harness/run-sast.sh --temoins` analyse chaque dossier de harness/sast/temoins/
#      comme une racine (les chemins des témoins sont ceux du produit) et le juge
#      (harness/sast_verdict.py temoins) : chaque règle chargée a son dossier, chaque ligne SAST-ROUGE
#      est signalée par sa règle, aucune ligne muette ne l'est, chaque témoin est analysé ;
#   2. sur une COPIE jetable de l'arbre (src/, frontend-todos/src/, harness/, docker/), chaque cas
#      posé puis retiré, rouge POUR SA RAISON :
#      - la copie intacte est verte (témoins compris dans l'arbre : ils ne sont pas analysés) ; un
#        cadre et un fetch fautifs dans harness/ la laissent verte (le harnais n'est pas le produit) ;
#      - `{@html` marqué nosemgrep SANS ligne au tri → rouge sur le constat ; ligne au tri pour une
#        règle sans exception → rouge « sans exception » ;
#      - une forme rouge de chaque règle du front sur un chemin du produit ;
#      - fichiers que l'analyse sauterait par défaut (tests/, build/, vendor/, .min.js, > 1 Mo, et
#        src/**/tests/) → rouge, constat ou « non analysé » ;
#      - `.semgrepignore` dans le produit → rouge ; frontend-todos/src absent → rouge ;
#      - argument inconnu → rouge ; une règle de front.yml au schéma cassé → rouge ; un fichier de
#        règles à la syntaxe YAML cassée → rouge ; un motif Rust illisible de regles.yml → rouge.
# Même script que kit-fastapi, aux chemins du produit Rust près (src/ au lieu de app/).
# Durée : environ une minute. Dans ci.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
F=frontend-todos/src
COPIE="$(mktemp -d)"
trap 'rm -rf "$COPIE"' EXIT
echec() { echo "sast-autotest: 🔴 $*"; exit 1; }

bash "$ROOT/harness/run-sast.sh" --temoins > "$COPIE/t.log" 2>&1 || { cat "$COPIE/t.log"; echec "les témoins ne sont pas tous signalés par leur règle"; }
grep -q "sast (témoins) : 🟢" "$COPIE/t.log" || { cat "$COPIE/t.log"; echec "le gate n'a pas jugé les témoins"; }
echo "  ✓ témoins : chaque règle signale ses lignes rouges, et elles seules"

# Copie : fichiers versionnés et nouveaux de src/, du front, harness/ et docker/ ; le binaire
# d'Opengrep (ignoré par git).
A="$COPIE/arbre"; mkdir -p "$A"
( cd "$ROOT" && git ls-files -co --exclude-standard -z -- src "$F" harness docker \
    | while IFS= read -r -d '' f; do [ -e "$f" ] && printf '%s\0' "$f"; done | xargs -0 cp --parents -t "$A" )
[ -d "$ROOT/harness/.outils" ] && cp -a "$ROOT/harness/.outils" "$A/harness/"
cp "$A/harness/sast/acceptes.txt" "$COPIE/acceptes.orig"

vert() {  # <description> [arguments de run-sast.sh]
  local d="$1"; shift
  bash "$A/harness/run-sast.sh" "$@" > "$COPIE/v.log" 2>&1 || { cat "$COPIE/v.log"; echec "$d : le gate est rouge"; }
  grep -q "^sast : 🟢" "$COPIE/v.log" || { cat "$COPIE/v.log"; echec "$d : le produit n'a pas été jugé"; }
  echo "  ✓ $d : sast vert"
}
rouge_pour() {  # <motif attendu> <description> [arguments de run-sast.sh]
  local motif="$1" d="$2"; shift 2
  if bash "$A/harness/run-sast.sh" "$@" > "$COPIE/r.log" 2>&1; then cat "$COPIE/r.log"; echec "$d : le gate reste vert"; fi
  grep -qF -- "$motif" "$COPIE/r.log" || { cat "$COPIE/r.log"; echec "$d : rouge pour une autre raison (attendu : $motif)"; }
  echo "  ✓ $d : sast rouge"
}
poser() {  # <chemin relatif> <contenu>
  mkdir -p "$(dirname "$A/$1")"; printf '%b' "$2" > "$A/$1"
}

vert "copie intacte, témoins compris"

# Exclusion par chemin : le harnais n'est pas analysé avec le produit.
poser harness/temoin-autotest.spec.ts '<iframe sandbox="allow-scripts" srcdoc="x"></iframe>\nfetch("/x");\n'
vert "cadre et fetch fautifs dans harness/"
rm -f "$A/harness/temoin-autotest.spec.ts"

# Règle sans exception : ni exception locale, ni ligne au tri.
poser "$F/temoin/Brut.svelte" '<script lang="ts">\n  let { t }: { t: string } = $props();\n</script>\n<p>{@html t}</p> <!-- nosemgrep: svelte-html-brut -->\n'
rouge_pour "svelte-html-brut $F/temoin/Brut.svelte : 1 constat(s), règle sans exception" "{@html marqué nosemgrep, sans ligne au tri"
rm -rf "$A/$F/temoin"
echo "svelte-html-brut $F/temoin/Brut.svelte 1" >> "$A/harness/sast/acceptes.txt"
rouge_pour "svelte-html-brut est sans exception" "ligne au tri pour svelte-html-brut, sans constat"
cp "$COPIE/acceptes.orig" "$A/harness/sast/acceptes.txt"

# Une forme rouge de chaque règle du front, sur un chemin du produit.
poser "$F/lib/temoin-dom.ts" 'export const poser = (el: HTMLElement, t: string) => { el.innerHTML = t; };\n'
rouge_pour "dom-html-brut $F/lib/temoin-dom.ts : 1 constat(s)" "innerHTML dans $F/lib/"
rm -rf "$A/$F/lib"
poser "$F/temoin/Cadre.svelte" '<iframe srcdoc="x" title="t"></iframe>\n'
rouge_pour "iframe-sans-sandbox $F/temoin/Cadre.svelte : 1 constat(s)" "iframe sans sandbox"
rm -rf "$A/$F/temoin"
poser "$F/temoin/Lien.svelte" '<a href="/x" target="_blank">x</a>\n'
rouge_pour "lien-nouvel-onglet-sans-rel $F/temoin/Lien.svelte : 1 constat(s)" "lien _blank sans rel"
rm -rf "$A/$F/temoin"
poser "$F/hors-transport.ts" 'export const lire = (u: string) => fetch(u);\n'
rouge_pour "fetch-hors-transport $F/hors-transport.ts : 1 constat(s)" "fetch( hors de transport.ts"
rm -f "$A/$F/hors-transport.ts"

# Ce qu'Opengrep sauterait par défaut est lu, ou rougit comme non analysé.
for f in "$F/tests/x.ts" "$F/build/x.ts" "$F/vendor/x.ts"; do
  poser "$f" 'export const lire = (u: string) => fetch(u);\n'
  rouge_pour "fetch-hors-transport $f : 1 constat(s)" "fetch dans $f (exclusion par défaut)"
  rm -rf "$(dirname "$A/$f")"
done
poser "$F/y.min.js" 'export const lire=(u)=>fetch(u);\n'
rouge_pour "fichier du produit non analysé : $F/y.min.js" "fetch dans un .min.js"
rm -f "$A/$F/y.min.js"
python3 -I -c 'import sys; open(sys.argv[1], "w").write("export const lire = (u: string) => fetch(u);\n" + "// " + "x" * 1100000 + "\n")' "$A/$F/gros.ts"
rouge_pour "fetch-hors-transport $F/gros.ts : 1 constat(s)" "fetch dans un fichier de plus de 1 Mo"
rm -f "$A/$F/gros.ts"
poser src/temoin/tests/t.rs 'pub fn f(c: &str) {\n    let _ = std::process::Command::new(c).status();\n}\n'
rouge_pour "execution-de-commande src/temoin/tests/t.rs : 1 constat(s)" "Command::new dans src/temoin/tests/"
rm -rf "$A/src/temoin"

# Un .semgrepignore dans le produit est une exception locale.
poser "$F/.semgrepignore" 'temoin/\n'
rouge_pour "fichier d'exclusion refusé (exception locale) : $F/.semgrepignore" ".semgrepignore dans le front"
rm -f "$A/$F/.semgrepignore"

# Le front absent : Docker monterait un dossier vide.
mv "$A/$F" "$A/$F.ailleurs"
rouge_pour "dossier du produit absent : $F" "$F absent"
mv "$A/$F.ailleurs" "$A/$F"

rouge_pour "argument inconnu" "argument inconnu" --inconnu

# Une règle au schéma cassé (message non textuel) ne disparaît pas en silence.
cp "$A/harness/sast/front.yml" "$COPIE/front.orig"
python3 -I - "$A/harness/sast/front.yml" <<'PY'
import re, sys
chemin = sys.argv[1]
texte = open(chemin, encoding="utf-8").read()
casse, n = re.subn(r"^(\s+)message: .*$", r"\1message: [casse, par, l, autotest]", texte, count=1, flags=re.MULTILINE)
assert n == 1, "front.yml : aucun message à casser"
open(chemin, "w", encoding="utf-8").write(casse)
PY
rouge_pour "règle attendue non chargée : svelte-html-brut" "règle de front.yml au schéma cassé"
cp "$COPIE/front.orig" "$A/harness/sast/front.yml"

# Un fichier de règles à la syntaxe YAML cassée : Opengrep peut le sauter sans changer son code de
# sortie (seul le SARIF le dit, dans invocations[].toolExecutionNotifications). Le verdict rougit.
printf '\n  - id: [syntaxe, cassee, par, l, autotest\n    : :\n' >> "$A/harness/sast/front.yml"
rouge_pour "rapport non produit" "fichier de règles à la syntaxe YAML cassée"
cp "$COPIE/front.orig" "$A/harness/sast/front.yml"

# Une règle lisible dont le motif ne s'analyse pas : Opengrep l'écarte et le dit seulement au SARIF.
cp "$A/harness/sast/regles.yml" "$COPIE/regles.orig"
python3 -I - "$A/harness/sast/regles.yml" <<'PY2'
import sys
chemin = sys.argv[1]
texte = open(chemin, encoding="utf-8").read()
ancien = '      - pattern: sqlx::query(&format!(...))'
assert texte.count(ancien) == 1, "regles.yml : motif à casser introuvable"
open(chemin, "w", encoding="utf-8").write(texte.replace(ancien, '      - pattern: sqlx::query(&format!(... + + ('))
PY2
rouge_pour "Opengrep signale « Rule parse error »" "motif de règle illisible (écarté par Opengrep)"
cp "$COPIE/regles.orig" "$A/harness/sast/regles.yml"

vert "copie remise en état"
echo "sast-autotest: 🟢 témoins signalés, exceptions refusées, front analysé, rien de sauté"
