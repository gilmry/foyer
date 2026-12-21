#!/usr/bin/env bash
# Gate `sast` : PLANCHER (skills/gates.md, second motif d'entrée : revue humaine faible ; décision
# du PO du 2026-12-02 pour kit-fastapi, nivellement des trois kits le 2026-12-20). Opengrep
# (tools/gates/ADR-outillage.md) ne publie pas d'image Docker : binaire de la version, empreinte
# vérifiée ici, exécuté SANS RÉSEAU dans l'image Rust du kit. Règles locales (harness/sast/*.yml :
# regles.yml pour src/, écrites pour Rust ; front.yml pour le front, identique à kit-fastapi ; un
# projet dérivé ajoute les siennes) : rien n'est téléchargé.
#
# Le produit analysé (PRODUIT ci-dessous) est monté seul : les tests et les témoins du harnais
# (harness/sast/temoins/) n'y entrent pas. Le verdict (harness/sast_verdict.py, commun aux trois
# kits) échoue FERMÉ : rouge sur un constat hors du tri harness/sast/acceptes.txt (raisons :
# harness/sast/TRIAGE.md), un tri mal formé ou périmé, une ligne au tri pour une règle SANS
# EXCEPTION, une règle déclarée non chargée ou chargée hors liste, une erreur ou un code non nul
# d'Opengrep, un fichier du produit non analysé, un `.semgrepignore`/`.opengrepignore` dans le
# produit, un rapport absent.
# `nosemgrep`/`nosem`/`noopengrep` sont désactivés (--disable-nosem) ; un `.semgrepignore` vide à la
# racine analysée remplace les exclusions par défaut (tests/, build/, dist/, vendor/) ; aucune borne
# de taille (--max-target-bytes 0).
#
#   bash harness/run-sast.sh              le produit
#   bash harness/run-sast.sh --temoins    les témoins (harness/sast/temoins/), par sast-autotest.sh
# Rapports : harness/rapports/sast/ (SARIF, format imposé pour les findings ; JSON des chemins lus).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRODUIT=(src frontend-todos/src)   # dossiers analysés, relatifs à la racine du projet
IMAGE=todo-kit-rust:local
case "$*" in
  "") MODE=produit ;;
  --temoins) MODE=temoins ;;
  *) echo "sast : 🔴 argument inconnu « $* » (seul --temoins est admis)"; exit 2 ;;
esac
VERSION="${SAST_OPENGREP_VERSION:-v2.1.0}"
EMPREINTE="${SAST_OPENGREP_SHA256:-d6a68a84c01a3d8ee933f60847decf1b4d0fd7791a26833b32b95922baf28974}"  # opengrep_linux_x86
BIN="$ROOT/harness/.outils/opengrep-$VERSION"
SORTIE="$ROOT/harness/rapports/sast"
[ "$MODE" = produit ] || SORTIE="$ROOT/harness/rapports/sast-temoins"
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

# Les règles seules (les témoins vivent à côté, sous harness/sast/temoins/).
REGLES="$(mktemp -d)"; VIDE="$(mktemp)"
trap 'rm -rf "$REGLES" "$VIDE"' EXIT
cp "$ROOT"/harness/sast/*.yml "$REGLES"/
chmod 755 "$REGLES"; chmod 644 "$REGLES"/* "$VIDE"
OPENGREP=(/opengrep scan --quiet --disable-nosem --max-target-bytes 0 --config /regles)
LANCER=(nice -n 19 docker run --rm --network none -u "$(id -u):$(id -g)" -e HOME=/tmp --tmpfs /tmp:exec
        -v "$BIN":/opengrep:ro -v "$REGLES":/regles:ro -v "$SORTIE":/out)

if [ "$MODE" = temoins ]; then
  # Un passage par règle, le dossier de la règle comme racine : les chemins des témoins sont ceux du produit.
  "${LANCER[@]}" -v "$ROOT/harness/sast/temoins":/temoins:ro "$IMAGE" sh -c '
    for d in /temoins/*/; do
      n=$(basename "$d"); mkdir -p "/tmp/t/$n"; cp -r "$d". "/tmp/t/$n/"; : > "/tmp/t/$n/.semgrepignore"
      ( cd "/tmp/t/$n" && "$@" --sarif-output="/out/$n.sarif" --json-output="/out/$n.json" . >/dev/null 2>"/out/$n.err"; echo $? > "/out/$n.code" )
    done' sh "${OPENGREP[@]}"
  python3 -I "$ROOT/harness/sast_verdict.py" temoins "$SORTIE" "$ROOT/harness/sast/temoins" "$ROOT/harness/sast"
  exit $?
fi

MONTAGES=()
for d in "${PRODUIT[@]}"; do
  [ -d "$ROOT/$d" ] || { echo "sast : 🔴 dossier du produit absent : $d (Docker monterait un dossier vide)"; exit 1; }
  MONTAGES+=(-v "$ROOT/$d":"/src/$d":ro)
done
"${LANCER[@]}" "${MONTAGES[@]}" -v "$VIDE":/src/.semgrepignore:ro -w /src "$IMAGE" \
  "${OPENGREP[@]}" --sarif-output=/out/opengrep.sarif --json-output=/out/opengrep.json . >/dev/null 2>"$SORTIE/erreurs.txt"
CODE=$?
if [ ! -s "$SORTIE/opengrep.sarif" ]; then
  echo "sast : 🔴 rapport non produit, code $CODE ($(tail -1 "$SORTIE/erreurs.txt" 2>/dev/null | cut -c1-120))"
  exit 1
fi
python3 -I "$ROOT/harness/sast_verdict.py" produit "$SORTIE" "$ROOT" "$ROOT/harness/sast" \
  "$ROOT/harness/sast/acceptes.txt" "$ROOT/harness/sast/TRIAGE.md" "$CODE" "${PRODUIT[@]}"
