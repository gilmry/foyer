#!/usr/bin/env bash
# Gate `sast` : PLANCHER (skills/gates.md, second motif d'entrée : revue humaine faible ; décision
# du PO du 2026-12-02 pour kit-fastapi, nivellement des trois kits le 2026-12-20). Rouge sur tout
# constat absent du tri versionné harness/sast/acceptes.txt, et quand le rapport n'est pas produit.
# Opengrep (tools/gates/ADR-outillage.md) ne publie pas d'image Docker : binaire de la version,
# empreinte vérifiée ici, exécuté SANS RÉSEAU dans l'image Rust du kit. Règles locales
# (harness/sast/*.yml, écrites pour Rust) : rien n'est téléchargé à l'analyse. Périmètre : src/.
# Verdict : harness/sast/verdict.py (bibliothèque standard, échoue fermé).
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
ensure_rust_image 2>/dev/null || { echo "sast : 🔴 rapport non produit (image du kit indisponible)"; exit 1; }
: > "$SORTIE/opengrep.sarif"
nice -n 19 docker run --rm --network none -u "$(id -u):$(id -g)" -e HOME=/tmp --tmpfs /tmp:exec \
  -v "$BIN":/opengrep:ro -v "$ROOT/harness/sast":/regles:ro -v "$ROOT/src":/src/src:ro \
  -v "$SORTIE/opengrep.sarif":/out.sarif todo-kit-rust:local \
  /opengrep scan --quiet --config /regles --sarif --output /out.sarif /src >/dev/null 2>"$SORTIE/erreurs.txt"
if [ ! -s "$SORTIE/opengrep.sarif" ]; then
  echo "sast : 🔴 rapport non produit ($(tail -1 "$SORTIE/erreurs.txt" 2>/dev/null | cut -c1-120))"
  exit 1
fi
python3 -I "$ROOT/harness/sast/verdict.py" "$SORTIE/opengrep.sarif" "$ROOT/harness/sast/acceptes.txt"
