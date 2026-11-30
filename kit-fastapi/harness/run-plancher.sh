#!/usr/bin/env bash
# Gate `plancher` (foyer#56) : le plancher mécanique de skills/gates.md, par Docker, mêmes
# commandes en local et en CI (exit 0 = 🟢, ≠0 = 🔴).
#
#   secrets   Gitleaks sur l'arbre de travail (et sur l'historique si le kit est la racine de son
#             dépôt) : bloquant. Un faux positif s'annote « gitleaks:allow » sur sa ligne, avec sa
#             raison. Seuls les dossiers jamais versionnés (dépendances installées, sorties) sont
#             exclus, par harness/gitleaks.toml ; jamais un dossier du projet.
#   sbom      Trivy → CycloneDX, à partir des VERROUS du kit (ce qui est livré, pas ce qui est
#             déclaré) : bloquant si absent ou vide. Deux nomenclatures : le back (sans les
#             dépendances de développement, qui ne partent pas) et le front (avec : l'îlot est
#             compilé, ses dépendances « dev » finissent dans le bundle livré).
#   sca       vulnérabilités des dépendances du SBOM (Trivy) : rapport d'EXIGENCE DE JALON, jamais
#             bloquant ; trié en gate review selon le plan de gestion des vulnérabilités.
# Le scan d'IMAGE (plancher « vulnérabilités conteneur ») n'est pas ici : sans objet pour un
# déploiement sur hébergement infogéré, il se joue là où une image est construite.
#
# Rapports : harness/rapports/plancher/ (ignoré par git), rattachés au commit (commit.txt) ; la CI
# les archive avec chaque version publiée (skills/gates.md : l'artefact de CI expire).
# Réseau : la première analyse SCA télécharge la base de Trivy (volume Docker foyer-trivy-cache).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GITLEAKS="${PLANCHER_GITLEAKS:-zricethezav/gitleaks:v8.30.1@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f}"
TRIVY="${PLANCHER_TRIVY:-aquasec/trivy:0.74.0@sha256:62b1e65e8869bc4b4c6aa4fa2b21595256c7c2f6018a9d9ad61caf87187c1969}"
# Verrous du kit versés au SBOM : « chemin dans le kit:chemin sous le nom que Trivy reconnaît ».
VERROUS_BACK=("requirements.lock:requirements.txt")   # le verrou d'exécution, empreintes comprises ; ni dev, ni agents
VERROUS_FRONT=("frontend-todos/package-lock.json:package-lock.json" "frontend-todos/package.json:package.json")
RAPPORTS="$ROOT/harness/rapports/plancher"
rouge() { echo "plancher: 🔴 $*"; exit 1; }

rm -rf "$RAPPORTS" && mkdir -p "$RAPPORTS/verrous"
{ git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo "hors-git"
  [ -z "$(git -C "$ROOT" status --porcelain -- . 2>/dev/null)" ] || echo "arbre modifié (non commité)"; } > "$RAPPORTS/commit.txt"
moi=(-u "$(id -u):$(id -g)")

# 1. Secrets.
docker run --rm "${moi[@]}" -v "$ROOT":/src:ro -v "$RAPPORTS":/out "$GITLEAKS" \
  dir /src --config /src/harness/gitleaks.toml --no-banner --redact --report-format json --report-path /out/secrets.json >/dev/null 2>&1 \
  || rouge "secret détecté (rapport masqué : harness/rapports/plancher/secrets.json)."
if [ "$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null || true)" = "$ROOT" ]; then
  docker run --rm "${moi[@]}" -v "$ROOT":/src:ro -v "$RAPPORTS":/out "$GITLEAKS" \
    git /src --config /src/harness/gitleaks.toml --no-banner --redact --report-format json --report-path /out/secrets-historique.json >/dev/null 2>&1 \
    || rouge "secret détecté dans l'historique git (rapport masqué : secrets-historique.json)."
fi
echo "  ✓ secrets : aucun (arbre de travail$( [ -f "$RAPPORTS/secrets-historique.json" ] && echo ' et historique'))"

# 2. SBOM CycloneDX, depuis les verrous : back, puis front.
sbom() {  # nom, options de Trivy, verrous…
  local nom="$1" opts="$2"; shift 2
  mkdir -p "$RAPPORTS/verrous/$nom"
  for v in "$@"; do
    [ -f "$ROOT/${v%%:*}" ] || rouge "verrou absent : ${v%%:*}"
    cp "$ROOT/${v%%:*}" "$RAPPORTS/verrous/$nom/${v#*:}"
  done
  # shellcheck disable=SC2086
  docker run --rm "${moi[@]}" -e HOME=/tmp -v "$RAPPORTS":/out "$TRIVY" \
    fs --quiet $opts --format cyclonedx --output "/out/sbom-$nom.cdx.json" "/out/verrous/$nom" \
    || rouge "Trivy n'a pas produit le SBOM $nom."
  local n; n="$(grep -c '"purl"' "$RAPPORTS/sbom-$nom.cdx.json" || true)"
  [ "${n:-0}" -gt 0 ] || rouge "SBOM $nom vide : aucun composant lu dans ses verrous."
  echo "  ✓ sbom $nom : $n composant(s), CycloneDX (harness/rapports/plancher/sbom-$nom.cdx.json)"
}
sbom back "" "${VERROUS_BACK[@]}"
sbom front "--include-dev-deps" "${VERROUS_FRONT[@]}"

# 3. SCA — rapport de jalon, jamais bloquant.
compte() { grep -o "\"Severity\": \"$2\"" "$1" | wc -l | tr -d ' '; }
for nom in back front; do
  r="$RAPPORTS/sca-$nom.json"
  if docker run --rm -e HOME=/tmp -v foyer-trivy-cache:/cache -v "$RAPPORTS":/out "$TRIVY" \
       sbom --quiet --cache-dir /cache --format json --exit-code 0 --output "/out/sca-$nom.json" "/out/sbom-$nom.cdx.json"; then
    echo "  ✓ sca $nom (jalon, non bloquant) : $(compte "$r" CRITICAL) critique(s), $(compte "$r" HIGH) haute(s), $(compte "$r" MEDIUM) moyenne(s), $(compte "$r" LOW) basse(s), $(compte "$r" UNKNOWN) non cotée(s) — à trier en gate review"
  else
    echo "  ⚠ sca $nom (jalon) : rapport non produit (base de vulnérabilités injoignable ?) ; le plancher n'en dépend pas"
  fi
done
echo "plancher: 🟢 aucun secret, SBOM produits et rattachés au commit."
