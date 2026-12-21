#!/usr/bin/env bash
# Gate `contrat` — le client TYPÉ committé (frontend-todos/src/generated/api.ts) est exactement celui
# que le contrat openapi/todos.openapi.json génère (anti-dérive). Le générateur est celui du front,
# frontend-todos/scripts/gen-api.mjs, rejoué vers un fichier temporaire : l'arbre est monté en
# lecture seule, il n'est pas écrit. Rouge si le client n'est pas générable depuis le contrat, s'il
# ne porte pas toutes les opérations du contrat ou ses schémas de sécurité, ou au premier octet
# d'écart. Tourne dans l'image node (publique). La comparaison contrat ↔ code servi est la règle C1
# du gate `verify` ; le gate lui-même est éprouvé par harness/front-autotest.sh.
# Une opération de NAVIGATION (succès en redirection 3xx : l'OIDC de ce kit) est portée par le client
# dans `navigations`, pas par un appel du transport : elle compte parmi les opérations générées.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_visual_image

docker run --rm -v "$ROOT":/app:ro -w /app/frontend-todos todo-kit-visual:local bash -c '
  API_TS_OUT=/tmp/api.ts node scripts/gen-api.mjs >/dev/null || { echo "contrat: 🔴 client non générable depuis le contrat"; exit 1; }
  n=$(grep -c "transport(" /tmp/api.ts || true)
  n=$(( n + $(node -e "const m=require(\"fs\").readFileSync(\"/tmp/api.ts\",\"utf8\").match(/export const navigations = (\{[^}]*\})/);console.log(m?Object.keys(JSON.parse(m[1])).length:0)") ))
  attendu=$(node -e "const s=require(\"/app/openapi/todos.openapi.json\");let n=0;for(const p of Object.values(s.paths))for(const v of [\"get\",\"post\",\"put\",\"patch\",\"delete\"])if(p[v])n++;console.log(n)")
  if [ "$n" != "$attendu" ]; then echo "contrat: 🔴 $n opération(s) générée(s) sur $attendu"; exit 1; fi
  schemas=$(node -e "console.log(Object.keys(require(\"/app/openapi/todos.openapi.json\").components.securitySchemes||{}).join(\" \"))")
  [ -n "$schemas" ] || { echo "contrat: 🔴 aucun schéma de sécurité au contrat"; exit 1; }
  for s in $schemas; do
    grep -qw -- "$s" /tmp/api.ts || { echo "contrat: 🔴 schéma de sécurité $s absent du client"; exit 1; }
  done
  [ -f src/generated/api.ts ] || { echo "contrat: 🔴 src/generated/api.ts absent (npm run gen:api)"; exit 1; }
  if ! cmp -s /tmp/api.ts src/generated/api.ts; then
    diff -u src/generated/api.ts /tmp/api.ts | head -20
    echo "contrat: 🔴 api.ts n est pas à jour du contrat — lancer : (cd frontend-todos && npm run gen:api), jamais à la main"; exit 1
  fi
  echo "contrat: 🟢 client typé à jour du contrat ($n opérations)"'
