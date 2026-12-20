#!/usr/bin/env bash
# Gate `mutation` : PLANCHER (skills/gates.md, second motif d'entrée : revue humaine faible ; même
# règle que kit-fastapi, nivellement du 2026-12-20). Rouge quand le score passe sous
# harness/mutation/seuil.txt, ou quand le rapport n'est pas produit. Question posée : un code cassé
# fait-il échouer un test ?
# cargo-mutants (version figée, image docker/mutants.Dockerfile), SANS RÉSEAU, sur une copie qu'il
# fait lui-même. Périmètre BORNÉ par défaut à src/application/mod.rs (les cas d'usage Todo et le
# cloisonnement par propriétaire, SEC-K10 et SEC-K11 : 16 mutants, environ 2 min en compilation
# incrémentale, 11 min à froid), jugé par les tests sans base (tests unitaires de la bibliothèque,
# tests/application.rs, identity.rs, personne.rs, protection.rs). Le périmètre complet (domaine et
# application, 334 mutants, environ trois heures) se joue au jalon :
# MUTATION_FICHIERS='src/domain/** src/application/**'. Un seul mutant à la fois (-j 1), délai par mutant borné. Compilation dans le volume
# todo_actix_target_mutants, jamais dans celui des autres gates.
# Le score est une MESURE, pas un objectif : un mutant survivant se trie (tué par un test, ou accepté
# avec sa raison dans harness/mutation/TRIAGE.md). Verdict : harness/mutation/verdict.py.
# Rapport : harness/rapports/mutation/ (outcomes.json, survivants.txt, sortie.txt).
# Durée : voir TRIAGE.md (mesurée) ; sur une machine partagée, sous le verrou des contrôles lourds.
# MUTATION_DELAI (secondes par mutant, 120), MUTATION_FICHIERS (src/application/mod.rs),
# MUTATION_TESTS (cibles de test passées à cargo test).
# Compilation incrémentale et sans symboles de débogage : un mutant se recompile en ~25 s.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/mutation"
source "$ROOT/harness/ensure-images.sh"
ensure_mutants_image 2>/dev/null || { echo "mutation : 🔴 rapport non produit (image todo-kit-mutants indisponible)"; exit 1; }
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
set -f  # les motifs vont à cargo-mutants tels quels, entre apostrophes (jamais développés par sh)
fichiers=""; for f in ${MUTATION_FICHIERS:-src/application/mod.rs}; do fichiers+=" --file '$f'"; done
DEBUT=$(date +%s)
# Conteneur nommé, arrêté en sortie : un `timeout` qui tue le client docker ne laisse pas tourner
# cargo-mutants (il continuerait dans le même volume de compilation).
NOM="todo-mutation-$$"; trap 'docker rm -f "$NOM" >/dev/null 2>&1' EXIT INT TERM
nice -n 19 docker run --rm --name "$NOM" --network none -v "$ROOT":/app:ro -w /app -v "$SORTIE":/rapport \
  -v todo_actix_cargo:/usr/local/cargo/registry -v todo_actix_target_mutants:/cible \
  -e CARGO_TARGET_DIR=/cible -e CARGO_NET_OFFLINE=true -e CARGO_INCREMENTAL=1 \
  -e CARGO_PROFILE_DEV_DEBUG=0 -e CARGO_PROFILE_TEST_DEBUG=0 \
  -e CARGO_BUILD_JOBS="${KIT_CARGO_JOBS:-4}" -e UID_HOTE="$(id -u):$(id -g)" todo-kit-mutants:local \
  sh -c 'cargo mutants --no-shuffle -j 1 --timeout "$0" --build-timeout 900'"$fichiers"' \
           --output /tmp/m -- --locked '"${MUTATION_TESTS:---lib --test application --test identity --test personne --test protection}"' \
           > /rapport/sortie.txt 2>&1; echo "code $?" >> /rapport/sortie.txt
         cp /tmp/m/mutants.out/outcomes.json /rapport/ 2>/dev/null; cp /tmp/m/mutants.out/missed.txt /rapport/survivants.txt 2>/dev/null
         cp /tmp/m/mutants.out/timeout.txt /rapport/delais.txt 2>/dev/null; chown -R "$UID_HOTE" /rapport' "${MUTATION_DELAI:-120}"
set +f
if [ ! -s "$SORTIE/outcomes.json" ]; then
  echo "mutation : 🔴 rapport non produit ($(tail -3 "$SORTIE/sortie.txt" 2>/dev/null | tr '\n' ' ' | cut -c1-200))"
  exit 1
fi
python3 -I "$ROOT/harness/mutation/verdict.py" "$SORTIE/outcomes.json" "$ROOT/harness/mutation/seuil.txt" "$(( $(date +%s) - DEBUT ))"
