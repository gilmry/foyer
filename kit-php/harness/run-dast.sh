#!/usr/bin/env bash
# DAST : PLANCHER (skills/gates.md, second motif d'entrée : revue humaine faible ; décision du PO
# du 2026-12-02, étendue à kit-php le 2026-12-20). Rouge sur toute règle absente de
# harness/dast/acceptes.txt, sur toute réponse 5xx de la cible, quand aucune réponse n'est lisible
# dans le journal de la cible (échec fermé, harness/dast_verdict.py), et quand le rapport n'est pas
# produit.
# OWASP ZAP (image épinglée par empreinte, tools/gates/ADR-outillage.md) importe le contrat
# versionné, appelle chaque opération avec un jeton porteur, et lit les réponses.
#   DAST_MODE=actif (défaut)  : ZAP attaque. Permis ICI parce que la cible est jetable et isolée
#                               (harness/cible-jetable.sh) ; JAMAIS contre un hébergement, qui
#                               appartient à un tiers.
# ZAP tourne `-silent` sur un réseau Docker interne : aucune requête ne sort. `DELETE
# /api/tokens/current` est retiré du contrat importé : il révoquerait le jeton du passage.
# Les réponses 5xx sont lues dans le journal de la cible (lignes « [cible] <code> », écrites par
# harness/cible-router.php : le serveur intégré de PHP ne journalise pas ces codes lui-même).
# Rapport : harness/rapports/dast/zap.sarif (constats, SARIF), zap.txt (journal de ZAP).
#   DAST_MODE=passif          : ZAP observe les réponses, il n'attaque pas (diagnostic seulement :
#                               une injection SQL posée exprès ne s'y voit pas, l'actif la voit).
# Durée : quelques minutes par adaptateur en actif. Dans ci.sh, une fois par adaptateur.
# DAST_HTTP=apiplatform|vanilla.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/dast"
ZAP="ghcr.io/zaproxy/zaproxy:2.17.1@sha256:d0fa70b1d435b883ed66ab97f8b50a5406dc75e9fbaeef80a8884293c8f9437c"
MODE="${DAST_MODE:-actif}"
source "$ROOT/harness/ensure-images.sh"; source "$ROOT/harness/cible-jetable.sh"
non_produit() { echo "dast : 🔴 rapport non produit ($1)"; exit 1; }
{ ensure_php_image && ensure_vendor; } 2>/dev/null || non_produit "image du kit indisponible"
docker image inspect "$ZAP" >/dev/null 2>&1 || docker pull -q "$ZAP" >/dev/null 2>&1 || non_produit "image de ZAP injoignable"
W="$(mktemp -d)"; chmod 777 "$W"
trap 'cible_nettoyer; rm -rf "$W" 2>/dev/null' EXIT
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
DEBUT=$(date +%s)
CIBLE_JOURNAL=info cible_demarrer "kit-dast-$$" "${DAST_HTTP:-apiplatform}" "$SORTIE" || non_produit "la cible n'a pas démarré"

# Le contrat RÉDUIT aux opérations servies (écrit par cible_demarrer, harness/contrat_servi.py).
python3 -I - "$SORTIE/contrat-servi.json" "$W/contrat.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1], encoding="utf-8"))
c["paths"].pop("/api/tokens/current", None)
json.dump(c, open(sys.argv[2], "w", encoding="utf-8"))
PY
{
cat <<'YAML'
env:
  contexts:
    - name: kit
      urls: ["http://cible:8080"]
  parameters: {failOnError: false, failOnWarning: false, progressToStdout: true}
jobs:
  - type: openapi
    parameters: {apiFile: /zap/wrk/contrat.json, targetUrl: "http://cible:8080", context: kit}
  - type: passiveScan-wait
    parameters: {maxDuration: 5}
YAML
[ "$MODE" = actif ] && cat <<'YAML'
  - type: activeScan
    parameters: {context: kit, maxScanDurationInMins: 10}
  - type: passiveScan-wait
    parameters: {maxDuration: 5}
YAML
cat <<'YAML'
  - type: report
    parameters: {template: sarif-json, reportDir: /zap/wrk, reportFile: zap.sarif}
YAML
} > "$W/plan.yaml"
# Le jeton passe par un fichier d'environnement, pas par la ligne de commande.
printf 'ZAP_AUTH_HEADER=Authorization\nZAP_AUTH_HEADER_VALUE=Bearer %s\nZAP_AUTH_HEADER_SITE=cible\n' "$CIBLE_JETON" > "$W/.env"; chmod 600 "$W/.env"
nice -n 19 docker run --rm --network "$CIBLE_ID" --env-file "$W/.env" -v "$W":/zap/wrk "$ZAP" \
  zap.sh -cmd -silent -autorun /zap/wrk/plan.yaml > "$SORTIE/zap.txt" 2>&1
code=$?; rm -f "$W/.env"
docker logs "$CIBLE_ID-cible" > "$SORTIE/cible.txt" 2>&1
cp "$W/zap.sarif.json" "$SORTIE/zap.sarif" 2>/dev/null   # le gabarit de ZAP ajoute .json
[ -s "$SORTIE/zap.sarif" ] || non_produit "ZAP n'a pas écrit son rapport, code $code ; voir harness/rapports/dast/zap.txt"
python3 -I - "$ROOT/harness" "$SORTIE" "$MODE" "${DAST_HTTP:-apiplatform}" "$(( $(date +%s) - DEBUT ))" "$ROOT/harness/dast/acceptes.txt" <<'PY'
import collections, json, os, sys
sys.path.insert(0, sys.argv.pop(1))
import dast_verdict
sortie, mode, http, duree = sys.argv[1:5]
runs = json.load(open(os.path.join(sortie, "zap.sarif"), encoding="utf-8")).get("runs", [])
par_niveau = collections.Counter(r.get("level", "?") for run in runs for r in run.get("results", []))
regles = sorted({r.get("ruleId", "?") for run in runs for r in run.get("results", [])})
journal = open(os.path.join(sortie, "cible.txt"), encoding="utf-8", errors="replace").read()
codes = dast_verdict.codes(journal)
acceptes = {l.split()[0] for l in open(sys.argv[5], encoding="utf-8") if l.strip() and not l.startswith("#")}
hors_tri = [r for r in regles if r not in acceptes]
erreurs = codes.get("5", 0)
ok = not dast_verdict.raisons_du_rouge(codes, hors_tri)
if not codes:
    print("  ✗ aucune réponse de la cible lue dans harness/rapports/dast/cible.txt : échec fermé")
for r in hors_tri:
    print("  ✗ règle %s hors du tri : %s" % (r, next((x["message"]["text"].splitlines()[0][:100] for run in runs for x in run.get("results", []) if x.get("ruleId") == r), "")))
if erreurs:
    print("  ✗ %d réponse(s) 5xx de la cible (harness/rapports/dast/cible.txt)" % erreurs)
print("dast : %s ZAP %s sur %s, %d constat(s) (%s), %d règle(s) ; réponses de la cible : %s — harness/rapports/dast/zap.sarif, %s s"
      % ("🟢" if ok else "🔴", mode, http, sum(par_niveau.values()), ", ".join("%s %d" % kv for kv in sorted(par_niveau.items())) or "aucun",
         len(regles), ", ".join("%sxx %d" % kv for kv in sorted(codes.items())) or "?", duree))
sys.exit(0 if ok else 1)
PY
