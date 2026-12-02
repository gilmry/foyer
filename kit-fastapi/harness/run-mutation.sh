#!/usr/bin/env bash
# Test de mutation (lettre de mission sécurité, story 3) : rapport d'EXIGENCE DE JALON
# (skills/gates.md), jamais bloquant. Question posée : un code cassé fait-il échouer un test ?
# mutmut (tools/gates/ADR-outillage.md), dans l'image du kit, SANS RÉSEAU, sur une copie : il mute
# app/domain/ et app/application/ seulement, jugés par les tests sans base (tests/unit,
# tests/application). Le score est une MESURE, pas un objectif : un mutant survivant se trie
# (tué par un test, ou accepté avec sa raison dans harness/mutation/TRIAGE.md).
# Rapport : harness/rapports/mutation/ (stats.json, survivants.txt, survivants.diff : la modification de chaque survivant, sortie.txt).
# Durée : plusieurs minutes. HORS ci.sh ; à lancer avant une gate review, sous le verrou des
# contrôles lourds sur une machine partagée.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/mutation"
source "$ROOT/harness/ensure-images.sh"
ensure_py_image 2>/dev/null || { echo "mutation (jalon) : ⚠ rapport non produit (image du kit indisponible) ; rien n'est bloqué"; exit 0; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp -r "$ROOT/app" "$ROOT/tests" "$W/"
find "$W" -name __pycache__ -prune -exec rm -rf {} +
cat > "$W/setup.cfg" <<'CFG'
[mutmut]
source_paths=app
only_mutate=
    app/domain/*
    app/application/*
also_copy=
    tests
pytest_add_cli_args_test_selection=
    tests/unit
    tests/application
pytest_add_cli_args=
    -p
    no:cacheprovider
CFG
DEBUT=$(date +%s)
docker run --rm -i --network none -u "$(id -u):$(id -g)" -v "$W":/w -w /w --tmpfs /tmp:exec \
  -e HOME=/tmp -e PYTHONPATH=/w -e PYTHONDONTWRITEBYTECODE=1 todo-kit-fastapi:local \
  sh -c 'python -m mutmut run --max-children "${MUTATION_ENFANTS:-4}" > /w/sortie.txt 2>&1; echo "code $?" >> /w/sortie.txt
         python -m mutmut export-cicd-stats >> /w/sortie.txt 2>&1; python -m mutmut results > /w/survivants.txt 2>&1
         grep ": survived" /w/survivants.txt | sed "s/^ *//; s/: survived//" | while read -r m; do
           echo "=== $m"; python -m mutmut show "$m" 2>/dev/null | grep -E "^[+-]" | grep -vE "^(\+\+\+|---)"; done > /w/survivants.diff'
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
cp "$W/sortie.txt" "$W/survivants.txt" "$W/survivants.diff" "$SORTIE/" 2>/dev/null
cp "$W/mutants/mutmut-cicd-stats.json" "$SORTIE/stats.json" 2>/dev/null
if [ -s "$SORTIE/stats.json" ]; then
  python3 -I -c 'import json,sys
s=json.load(open(sys.argv[1])); t=s.get("total",0); k=s.get("killed",0); v=s.get("survived",0)
juges=k+v
print("mutation (jalon, non bloquant) : %d mutants, %d tués, %d survivants, %d sans test, %d autres ; score %s — harness/rapports/mutation/, %s s"
      % (t,k,v,s.get("no_tests",0),t-k-v-s.get("no_tests",0), ("%.1f %%"%(100*k/juges)) if juges else "n/d", sys.argv[2]))' "$SORTIE/stats.json" "$(( $(date +%s) - DEBUT ))"
else
  echo "mutation (jalon) : ⚠ rapport non produit ; rien n'est bloqué ($(tail -2 "$SORTIE/sortie.txt" 2>/dev/null | tr '\n' ' ' | cut -c1-200))"
fi
exit 0
