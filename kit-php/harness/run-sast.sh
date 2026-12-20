#!/usr/bin/env bash
# SAST (lettre de mission sécurité, story 1) : PLANCHER (skills/gates.md, second motif d'entrée :
# revue humaine faible ; décision du PO du 2026-12-02). Rouge sur tout constat absent du tri
# versionné harness/sast/acceptes.txt, et quand le rapport n'est pas produit. Opengrep
# (tools/gates/ADR-outillage.md) ne publie pas d'image Docker : binaire de la version, empreinte
# vérifiée ici, exécuté SANS RÉSEAU dans l'image du kit. Règles locales (harness/sast/*.yml) :
# rien n'est téléchargé à l'analyse.
# Rapport SARIF (format imposé pour les findings) : harness/rapports/sast/opengrep.sarif.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${SAST_OPENGREP_VERSION:-v2.1.0}"
EMPREINTE="${SAST_OPENGREP_SHA256:-d6a68a84c01a3d8ee933f60847decf1b4d0fd7791a26833b32b95922baf28974}"  # opengrep_linux_x86
BIN="$ROOT/harness/.outils/opengrep-$VERSION"
SORTIE="$ROOT/harness/rapports/sast"
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
conforme() { echo "$EMPREINTE  $BIN" | sha256sum -c --status 2>/dev/null; }
if ! conforme; then
  mkdir -p "$(dirname "$BIN")"
  curl -fsSL -m 300 -o "$BIN" "https://github.com/opengrep/opengrep/releases/download/$VERSION/opengrep_linux_x86" 2>/dev/null
  if ! conforme; then
    rm -f "$BIN"
    echo "sast : 🔴 rapport non produit (binaire d'Opengrep injoignable, ou empreinte inattendue)"
    exit 1
  fi
  chmod +x "$BIN"
fi
source "$ROOT/harness/ensure-images.sh"
ensure_php_image 2>/dev/null || { echo "sast : 🔴 rapport non produit (image du kit indisponible)"; exit 1; }
: > "$SORTIE/opengrep.sarif"
docker run --rm --network none -u "$(id -u):$(id -g)" -e HOME=/tmp --tmpfs /tmp:exec \
  -v "$BIN":/opengrep:ro -v "$ROOT/harness/sast":/regles:ro -v "$ROOT/src":/src/src:ro -v "$ROOT/bin":/src/bin:ro -v "$ROOT/public":/src/public:ro \
  -v "$SORTIE/opengrep.sarif":/out.sarif todo-kit-php:local \
  /opengrep scan --quiet --config /regles --sarif --output /out.sarif /src >/dev/null 2>"$SORTIE/erreurs.txt"
if [ ! -s "$SORTIE/opengrep.sarif" ]; then
  echo "sast : 🔴 rapport non produit ($(tail -1 "$SORTIE/erreurs.txt" 2>/dev/null | cut -c1-120))"
  exit 1
fi
python3 -I - "$SORTIE/opengrep.sarif" "$ROOT/harness/sast/acceptes.txt" <<'PY'
import collections, json, sys
runs = json.load(open(sys.argv[1], encoding="utf-8")).get("runs", [])
# Échoue fermé : une règle illisible est sautée par Opengrep sans changer son code de sortie.
pannes = [n["message"]["text"].splitlines()[0] for run in runs for inv in run.get("invocations", [])
          for n in inv.get("toolExecutionNotifications", []) if n.get("level") == "error"]
pannes += ["exécution non réussie"] if any(not inv.get("executionSuccessful", False) for run in runs for inv in run.get("invocations", [])) else []
if not runs or pannes:
    for p in pannes:
        print("  ✗ " + p[:160])
    print("sast : 🔴 rapport incomplet (règle illisible ou analyse en échec) — harness/rapports/sast/opengrep.sarif")
    sys.exit(1)
vus = collections.Counter()
for run in runs:
    for r in run.get("results", []):
        regle = r.get("ruleId", "?").rsplit(".", 1)[-1]
        uri = r["locations"][0]["physicalLocation"]["artifactLocation"]["uri"]
        vus[(regle, uri.split("/src/", 1)[-1].lstrip("/"))] += 1
acceptes = {}
for ligne in open(sys.argv[2], encoding="utf-8"):
    ligne = ligne.split("#", 1)[0].split()
    if len(ligne) == 3:
        acceptes[(ligne[0], ligne[1])] = int(ligne[2])
hors_tri = [(k, n) for k, n in sorted(vus.items()) if n > acceptes.get(k, 0)]
total = sum(vus.values())
if hors_tri:
    for (regle, fichier), n in hors_tri:
        print("  ✗ %s %s : %d constat(s), %d accepté(s)" % (regle, fichier, n, acceptes.get((regle, fichier), 0)))
    print("sast : 🔴 %d constat(s), dont des constats hors du tri (harness/sast/acceptes.txt) — harness/rapports/sast/opengrep.sarif" % total)
    sys.exit(1)
print("sast : 🟢 %d constat(s), tous acceptés au tri — harness/rapports/sast/opengrep.sarif" % total)
PY
