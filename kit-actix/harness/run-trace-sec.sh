#!/usr/bin/env bash
# Gate `trace-sec` : chaque exigence SEC-xxx du modèle de menaces est citée par un test
# (Foyer, skills/cycle-dev.md §Tracer SEC-xxx jusqu'au test). Sur le poste, python3 seul.
#
#   bash harness/run-trace-sec.sh                          au fil de l'eau : aucune citation inconnue
#   TRACE_SEC_EXIGE=SEC-001,SEC-004 bash harness/run-…     les exigences de la story en cours ont un test
#   TRACE_SEC_COMPLET=1 bash harness/run-trace-sec.sh      avant promotion : tout a un test ou un motif
#
# Réglages : TRACE_SEC_EXIGENCES (défaut docs/conception/04-architecture.md), TRACE_SEC_TESTS
# (défaut « tests src »). Dispenses motivées : docs/conception/sec-hors-test.md, s'il existe.
# Le kit nu n'a pas de conception : le gate est alors « non joué », jamais vert.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
EXIGENCES="${TRACE_SEC_EXIGENCES:-docs/conception/04-architecture.md}"
if [ -z "${TRACE_SEC_EXIGENCES:-}" ] && [ ! -d docs/conception ]; then
  echo "trace-sec ⏭ non joué : pas de docs/conception/ (kit nu, aucun modèle de menaces)."
  exit 0
fi
[ -f "$EXIGENCES" ] || { echo "trace-sec 🔴 $EXIGENCES introuvable : le modèle de menaces manque."; exit 1; }
args=(--exigences "$EXIGENCES" --json harness/rapports/trace-sec.json)
for dossier in ${TRACE_SEC_TESTS:-tests src}; do args+=(--tests "$dossier"); done
[ -z "${TRACE_SEC_EXIGE:-}" ] || args+=(--exige "$TRACE_SEC_EXIGE")
[ "${TRACE_SEC_COMPLET:-0}" != 1 ] || args+=(--complet)
[ ! -f docs/conception/sec-hors-test.md ] || args+=(--hors-test docs/conception/sec-hors-test.md)
exec python3 harness/trace_sec.py "${args[@]}"
