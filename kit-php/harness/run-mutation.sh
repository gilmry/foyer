#!/usr/bin/env bash
# Test de mutation : PLANCHER (skills/gates.md, second motif d'entrée : revue humaine faible ;
# décision du PO du 2026-12-02, étendue à kit-php le 2026-12-20). Rouge quand le score passe sous
# harness/mutation/seuil.txt, ou quand le rapport n'est pas produit. Question posée : un code cassé
# fait-il échouer un test ?
# Infection (phar épinglé par empreinte, comme Opengrep), dans l'image du kit augmentée de PCOV
# (harness/mutation/Dockerfile), SANS RÉSEAU, sur une copie : il mute src/Domain/ et
# src/Application/ seulement, jugés par les tests sans base (tests/Unit, tests/Application, le
# PHPUnit du kit). Le score est une MESURE, pas un objectif : un mutant survivant se trie (tué par
# un test, ou accepté avec sa raison dans harness/mutation/TRIAGE.md).
# Score = mutants détectés (tués, en délai dépassé, en erreur) / mutants couverts par un test
# (détectés + survivants) ; les mutants qu'aucun test n'exécute sont comptés à part.
# Rapport : harness/rapports/mutation/ (infection.json, survivants.txt : le diff de chaque
# survivant, sortie.txt).
# Durée : environ une minute. Dans ci.sh ; sur une machine partagée, sous le verrou des contrôles
# lourds. MUTATION_ENFANTS (4) : processus parallèles.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/mutation"
VERSION="${MUTATION_INFECTION_VERSION:-0.35.16}"
EMPREINTE="${MUTATION_INFECTION_SHA256:-151ebb47ad0d5b74529c35cc774d370e33f94496e337ba05f7e166452fdaa649}"
PHAR="$ROOT/harness/.outils/infection-$VERSION.phar"
non_produit() { echo "mutation : 🔴 rapport non produit ($1)"; exit 1; }
conforme() { echo "$EMPREINTE  $PHAR" | sha256sum -c --status 2>/dev/null; }
if ! conforme; then
  mkdir -p "$(dirname "$PHAR")"
  curl -fsSL -m 300 -o "$PHAR" "https://github.com/infection/infection/releases/download/$VERSION/infection.phar" 2>/dev/null
  conforme || { rm -f "$PHAR"; non_produit "phar d'Infection injoignable, ou empreinte inattendue"; }
fi
source "$ROOT/harness/ensure-images.sh"
ensure_php_image 2>/dev/null || non_produit "image du kit indisponible"
docker build -q -t todo-kit-php-mutation:local "$ROOT/harness/mutation" >/dev/null 2>&1 || non_produit "image de mutation (PCOV) indisponible"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/harness"
cp -r "$ROOT/src" "$ROOT/tests" "$ROOT/database" "$W/"
# barriere_de_ligne.php : le lecteur des migrations (règle R1) que tests/Unit/BarriereDeLigneTest.php juge.
cp "$ROOT/harness/bootstrap.php" "$ROOT/harness/phpunit.xml" "$ROOT/harness/.phpunit.phar" "$ROOT/harness/barriere_de_ligne.php" "$W/harness/"
cp "$PHAR" "$W/infection.phar"
cat > "$W/infection.json5" <<'JSON'
{
    "source": {"directories": ["src/Domain", "src/Application"]},
    "phpUnit": {"configDir": "harness", "customPath": "harness/.phpunit.phar"},
    "logs": {"json": "infection.json", "text": "survivants.txt", "summary": "resume.txt"},
    "tmpDir": "/tmp/infection",
    "timeout": 30
}
JSON
DEBUT=$(date +%s)
nice -n 19 docker run --rm --network none -u "$(id -u):$(id -g)" -v "$W":/w -w /w --tmpfs /tmp:exec -e HOME=/tmp -e TZ=UTC \
  todo-kit-php-mutation:local sh -c 'php -d memory_limit=1G infection.phar --no-progress --no-interaction --show-mutations=0 \
    --only-covering-test-cases --threads="${0:-4}" --logger-text=survivants.txt > sortie.txt 2>&1; echo "code $?" >> sortie.txt' \
  "${MUTATION_ENFANTS:-4}"
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
cp "$W/sortie.txt" "$W/infection.json" "$W/survivants.txt" "$W/resume.txt" "$SORTIE/" 2>/dev/null
[ -s "$SORTIE/infection.json" ] || non_produit "$(tail -3 "$SORTIE/sortie.txt" 2>/dev/null | tr '\n' ' ' | cut -c1-200)"
python3 -I -c 'import json,sys
s=json.load(open(sys.argv[1]))["stats"]
tues=s.get("killedCount",0)+s.get("timedOutCount",s.get("timeOutCount",0))+s.get("errorCount",0)+s.get("syntaxErrorCount",0)
surv=s.get("escapedCount",0)
seuil=float([l for l in open(sys.argv[3]) if l.strip() and not l.startswith("#")][0])
juges=tues+surv
score=100*tues/juges if juges else 0.0
ok=juges>0 and score>=seuil
print("mutation : %s %d mutants, %d détectés, %d survivants, %d sans test ; score %.1f %% (seuil %g %%) — harness/rapports/mutation/, %s s"
      % ("🟢" if ok else "🔴", s.get("totalMutantsCount",0), tues, surv, s.get("notCoveredCount",0), score, seuil, sys.argv[2]))
sys.exit(0 if ok else 1)' "$SORTIE/infection.json" "$(( $(date +%s) - DEBUT ))" "$ROOT/harness/mutation/seuil.txt"
