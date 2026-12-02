#!/usr/bin/env bash
# SAST (lettre de mission sécurité, story 1) : rapport d'EXIGENCE DE JALON (skills/gates.md),
# jamais bloquant ; trié en gate review au seuil du niveau CyFun visé. Opengrep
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
    echo "sast (jalon) : ⚠ rapport non produit (binaire d'Opengrep injoignable, ou empreinte inattendue) ; rien n'est bloqué"
    exit 0
  fi
  chmod +x "$BIN"
fi
source "$ROOT/harness/ensure-images.sh"
ensure_py_image 2>/dev/null || { echo "sast (jalon) : ⚠ rapport non produit (image du kit indisponible) ; rien n'est bloqué"; exit 0; }
: > "$SORTIE/opengrep.sarif"
docker run --rm --network none -u "$(id -u):$(id -g)" -e HOME=/tmp --tmpfs /tmp:exec \
  -v "$BIN":/opengrep:ro -v "$ROOT/harness/sast":/regles:ro -v "$ROOT/app":/src/app:ro \
  -v "$SORTIE/opengrep.sarif":/out.sarif todo-kit-fastapi:local \
  /opengrep scan --quiet --config /regles --sarif --output /out.sarif /src >/dev/null 2>"$SORTIE/erreurs.txt"
if [ -s "$SORTIE/opengrep.sarif" ]; then
  n="$(grep -o '"ruleId"' "$SORTIE/opengrep.sarif" | wc -l | tr -d ' ')"
  echo "sast (jalon, non bloquant) : $n constat(s) d'Opengrep — harness/rapports/sast/opengrep.sarif, à trier en gate review"
else
  echo "sast (jalon) : ⚠ rapport non produit ; rien n'est bloqué ($(tail -1 "$SORTIE/erreurs.txt" 2>/dev/null | cut -c1-120))"
fi
exit 0
