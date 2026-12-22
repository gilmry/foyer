#!/usr/bin/env bash
# Témoins de comportement du gate `contrat`, joués sur une COPIE jetable de l'arbre :
#   1. témoin de départ : la copie intacte est verte (le rouge qui suit vient bien de l'écart) ;
#   2. frontend-todos/src/generated/api.ts altéré d'un octet → `run-contract.sh` rouge, pour cette
#      raison ;
#   3. une opération ajoutée au contrat sans régénérer le client → rouge, pour cette raison.
# Quelques secondes. Dans ci.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COPIE="$(mktemp -d)"
trap 'rm -rf "$COPIE"' EXIT
echec() { echo "front-autotest: 🔴 $*"; exit 1; }

# Fichiers versionnés et nouveaux, sans les ignorés ni les supprimés de l'arbre de travail.
( cd "$ROOT" && git ls-files -co --exclude-standard -z -- openapi frontend-todos harness \
    | while IFS= read -r -d '' f; do [ -e "$f" ] && printf '%s\0' "$f"; done | xargs -0 cp --parents -t "$COPIE" )

bash "$COPIE/harness/run-contract.sh" > "$COPIE/c0.log" 2>&1 || { cat "$COPIE/c0.log"; echec "la copie intacte n'est pas verte au gate contrat"; }
echo "  ✓ copie intacte : contrat vert"

printf ' ' >> "$COPIE/frontend-todos/src/generated/api.ts"
if bash "$COPIE/harness/run-contract.sh" > "$COPIE/c1.log" 2>&1; then echec "api.ts altéré : le gate contrat reste vert"; fi
grep -q "n est pas à jour du contrat" "$COPIE/c1.log" || { cat "$COPIE/c1.log"; echec "api.ts altéré : rouge pour une autre raison"; }
echo "  ✓ api.ts altéré d'un octet : contrat rouge"
cp "$ROOT/frontend-todos/src/generated/api.ts" "$COPIE/frontend-todos/src/generated/api.ts"

python3 -I - "$COPIE/openapi/todos.openapi.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1], encoding="utf-8"))
c["paths"]["/api/temoin"] = {"get": {"operationId": "temoinAutotest", "responses": {"200": {"description": "OK"}}}}
json.dump(c, open(sys.argv[1], "w", encoding="utf-8"), ensure_ascii=False, indent=2)
PY
if bash "$COPIE/harness/run-contract.sh" > "$COPIE/c2.log" 2>&1; then echec "opération ajoutée au contrat : le gate contrat reste vert"; fi
grep -q "n est pas à jour du contrat" "$COPIE/c2.log" || { cat "$COPIE/c2.log"; echec "opération ajoutée : rouge pour une autre raison"; }
echo "  ✓ opération ajoutée au contrat sans régénérer le client : contrat rouge"

echo "front-autotest: 🟢 le gate contrat rougit sur un écart d'un octet et sur une opération non générée"
