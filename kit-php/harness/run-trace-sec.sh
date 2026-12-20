#!/usr/bin/env bash
# Gate `trace-sec` : chaque exigence de sécurité est citée par un test
# (Foyer, skills/cycle-dev.md §Tracer SEC-xxx jusqu'au test). Sur le poste, python3 seul.
# Deux séries, lues ensemble : `SEC-Kxx`, les exigences du kit (docs/modele-de-menaces.md), et
# `SEC-xxx`, celles du projet (docs/conception/04-architecture.md, quand la conception existe).
#
#   bash harness/run-trace-sec.sh                          au fil de l'eau : aucune citation inconnue
#   TRACE_SEC_EXIGE=SEC-001,SEC-004 bash harness/run-…     les exigences de la story en cours ont un test
#   TRACE_SEC_COMPLET=1 bash harness/run-trace-sec.sh      avant promotion : tout a un test ou un motif
#
# Réglages : TRACE_SEC_EXIGENCES (défaut : les deux fichiers ci-dessus, ceux qui existent),
# TRACE_SEC_TESTS (défaut : tests, harness/integration-todos.php, harness/lib-e2e.sh,
# harness/e2e-smoke.sh, harness/e2e-apiplatform.sh). Dispenses
# motivées : docs/sec-hors-test.md (kit) et docs/conception/sec-hors-test.md (projet).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
args=(--json harness/rapports/trace-sec.json)
n=0
for f in ${TRACE_SEC_EXIGENCES:-docs/modele-de-menaces.md docs/conception/04-architecture.md}; do
  if [ -f "$f" ]; then args+=(--exigences "$f"); n=$((n + 1))
  elif [ -n "${TRACE_SEC_EXIGENCES:-}" ]; then echo "trace-sec 🔴 $f introuvable : le modèle de menaces manque."; exit 1; fi
done
[ "$n" -gt 0 ] || { echo "trace-sec ⏭ non joué : aucun modèle de menaces (ni docs/modele-de-menaces.md, ni docs/conception/)."; exit 0; }
for cible in ${TRACE_SEC_TESTS:-tests harness/integration-todos.php harness/lib-e2e.sh harness/e2e-smoke.sh harness/e2e-apiplatform.sh harness/e2e-chiffrement.sh harness/e2e-effacement.sh}; do
  [ -n "${TRACE_SEC_TESTS:-}" ] || [ -e "$cible" ] || continue
  args+=(--tests "$cible")
done
[ -z "${TRACE_SEC_EXIGE:-}" ] || args+=(--exige "$TRACE_SEC_EXIGE")
[ "${TRACE_SEC_COMPLET:-0}" != 1 ] || args+=(--complet)
motifs="$(mktemp)"; trap 'rm -f "$motifs"' EXIT
cat docs/sec-hors-test.md docs/conception/sec-hors-test.md > "$motifs" 2>/dev/null || true
[ ! -s "$motifs" ] || args+=(--hors-test "$motifs")
python3 harness/trace_sec.py "${args[@]}"
