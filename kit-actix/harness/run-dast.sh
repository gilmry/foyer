#!/usr/bin/env bash
# Gate `dast` : PLANCHER (skills/gates.md, second motif d'entrée : revue humaine faible ; même règle
# que kit-fastapi, nivellement du 2026-12-20). Rouge sur toute règle absente de
# harness/dast/acceptes.txt, sur toute réponse 5xx ou panique de la cible, et quand le rapport n'est
# pas produit. OWASP ZAP (image épinglée par empreinte, la même que kit-fastapi) importe le contrat
# versionné, appelle chaque opération avec un jeton porteur, et lit les réponses.
#   DAST_MODE=actif (défaut)  : ZAP attaque. Permis ICI parce que la cible est jetable et isolée
#                               (harness/cible-jetable.sh) ; JAMAIS contre un hébergement, qui
#                               appartient à un tiers.
#   DAST_MODE=passif          : ZAP observe, il n'attaque pas (diagnostic seulement).
# ZAP tourne `-silent` sur un réseau Docker interne : aucune requête ne sort. `logout` est retiré du
# contrat importé : il révoquerait le jeton du passage. Les statuts se lisent au journal d'accès du
# serveur (`journal_reponses`, src/http/mod.rs) par harness/dast_verdict.py, commun aux trois kits ;
# harness/dast/verdict.py y ajoute les paniques (échoue fermé, aussi sans réponse lue).
# Rapport : harness/rapports/dast/zap.sarif (SARIF), zap.txt (journal de ZAP), cible.txt.
# DAST_PERSISTANCE=cqrs (défaut) | orm. Durée : environ 4 min en actif. Dans ci.sh.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/dast$([ "${TODO_HTTP:-actix}" = actix ] || echo "-$TODO_HTTP")"
ZAP="ghcr.io/zaproxy/zaproxy:2.17.1@sha256:d0fa70b1d435b883ed66ab97f8b50a5406dc75e9fbaeef80a8884293c8f9437c"
MODE="${DAST_MODE:-actif}"
PERSISTANCE="${DAST_PERSISTANCE:-cqrs}"
source "$ROOT/harness/ensure-images.sh"; source "$ROOT/harness/cible-jetable.sh"
non_produit() { echo "dast : 🔴 rapport non produit ($1)"; exit 1; }
case "$MODE" in actif|passif) ;; *) non_produit "DAST_MODE vaut actif ou passif (reçu : $MODE)" ;; esac
docker image inspect "$ZAP" >/dev/null 2>&1 || docker pull -q "$ZAP" >/dev/null 2>&1 || non_produit "image de ZAP injoignable"
W="$(mktemp -d)"; chmod 777 "$W"
trap 'cible_nettoyer; rm -rf "$W" 2>/dev/null' EXIT
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
DEBUT=$(date +%s)
cible_construire || non_produit "le serveur ne compile pas"
cible_demarrer "kit-dast-$$" "$PERSISTANCE" "$SORTIE" || non_produit "la cible n'a pas démarré"

python3 -I - "$ROOT/openapi/todos.openapi.json" "$W/contrat.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1], encoding="utf-8"))
c["paths"].pop("/api/auth/logout", None)
c["servers"] = [{"url": "http://cible:8080"}]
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
python3 -I "$ROOT/harness/dast/verdict.py" "$SORTIE" "$MODE" "$PERSISTANCE" "$(( $(date +%s) - DEBUT ))" "$ROOT/harness/dast/acceptes.txt"
