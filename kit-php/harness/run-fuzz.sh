#!/usr/bin/env bash
# Fuzz du contrat (lettre de mission sécurité, story 4) : PLANCHER (skills/gates.md, second motif
# d'entrée : revue humaine faible ; décision du PO du 2026-12-02, étendue à kit-php le 2026-12-20).
# Rouge sur toute opération en échec, sur un adaptateur sans passage, et quand le rapport n'est pas
# produit. Cible : « aucune erreur 500 déclenchable par l'appelant », sur les DEUX adaptateurs HTTP
# (API Platform, vanilla), à partir du contrat versionné openapi/todos.openapi.json.
# Schemathesis (image épinglée par empreinte), déterministe (graine fixe). Cible JETABLE et
# ISOLÉE (harness/cible-jetable.sh : réseau Docker interne, base à elle, aucun port publié).
# `DELETE /api/tokens/current` (revokeToken) est exclu : il révoquerait le jeton du fuzz. Les
# opérations que vanilla ne sert pas (connexion, inscription, émission de jeton) y rendent 404 :
# ce n'est pas un échec pour ce contrôle, qui ne cherche que les 5xx.
# Méthodes inattendues éprouvées : get, put, post, delete, options, patch (harness/fuzz/schemathesis.toml).
# QUERY et TRACE n'y sont pas : le serveur intégré de PHP, qui sert la cible jetable, les refuse
# lui-même (501 « Request method not supported ») AVANT le contrôleur frontal ; ce 501 ne dit rien
# de l'application et l'hébergeur (Apache) ne le rend pas. Mesuré le 2026-12-20.
# Rapport : harness/rapports/fuzz/<adaptateur>/ (JUnit, sortie.txt).
# Durée : quelques minutes. Dans ci.sh. FUZZ_EXEMPLES (60), FUZZ_HTTP ("apiplatform vanilla").
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SORTIE="$ROOT/harness/rapports/fuzz"
ST="schemathesis/schemathesis:v4.34.4@sha256:1d25affc81d9ba08d6a6720ec645d6b95722b510d6ca69ff4395ef146d3270fe"
source "$ROOT/harness/ensure-images.sh"; source "$ROOT/harness/cible-jetable.sh"
{ ensure_php_image && ensure_vendor; } 2>/dev/null || { echo "fuzz : 🔴 rapport non produit (image du kit indisponible)"; exit 1; }
trap cible_nettoyer EXIT
rm -rf "$SORTIE" && mkdir -p "$SORTIE"
DEBUT=$(date +%s)

un_passage() {  # $1 : adaptateur HTTP
  local d="$SORTIE/$1"
  mkdir -p "$d"
  cible_demarrer "kit-fuzz-$$" "$1" "$d" || return 1
  # Le jeton passe par un fichier d'en-têtes monté, pas par la ligne de commande.
  printf 'Authorization: Bearer %s\n' "$CIBLE_JETON" > "$d/.entete"; chmod 600 "$d/.entete"
  nice -n 19 docker run --rm --network "$CIBLE_ID" -u "$(id -u):$(id -g)" -v "$ROOT/openapi":/contrat:ro -v "$ROOT/harness/fuzz":/reglage:ro -v "$d":/rapport \
    --entrypoint sh "$ST" -c 'exec schemathesis --config-file /reglage/schemathesis.toml run /contrat/todos.openapi.json --url http://cible:8080 \
      -H "$(cat /rapport/.entete)" --checks not_a_server_error --exclude-operation-id revokeToken \
      --max-examples "$0" --seed 1 --generation-deterministic --continue-on-failure \
      --report junit --report-dir /rapport' "${FUZZ_EXEMPLES:-60}" > "$d/sortie.txt" 2>&1
  echo $? > "$d/code"; rm -f "$d/.entete"
  docker logs "$CIBLE_ID-cible" > "$d/cible.txt" 2>&1
  cible_nettoyer
}

for http in ${FUZZ_HTTP:-apiplatform vanilla}; do
  un_passage "$http" || { echo "  ✗ $http : la cible n'a pas démarré"; cible_nettoyer; }
done

# Résumé lu dans le JUnit de l'outil (un résultat de test n'est pas un constat : pas de SARIF
# fabriqué ici, tools/gates/ADR-outillage.md).
python3 -I - "$SORTIE" "$(( $(date +%s) - DEBUT ))" ${FUZZ_HTTP:-apiplatform vanilla} <<'PY'
import glob, os, re, sys
import xml.etree.ElementTree as ET
sortie, duree, attendus = sys.argv[1], sys.argv[2], sys.argv[3:]
lignes = []
rouge = False
vus = set()
for d in sorted(glob.glob(os.path.join(sortie, "*", ""))):
    http = os.path.basename(os.path.dirname(d))
    vus.add(http)
    cas = echecs = 0
    for x in glob.glob(os.path.join(d, "*.xml")):
        for tc in ET.parse(x).getroot().iter("testcase"):
            cas += 1
            echecs += 1 if (tc.findall("failure") or tc.findall("error")) else 0
    try:
        txt = open(os.path.join(d, "sortie.txt"), encoding="utf-8", errors="replace").read()
    except OSError:
        txt = ""
    m = re.search(r"Test cases:\s*\n\s*(.+)", txt)
    code = open(os.path.join(d, "code")).read().strip() if os.path.exists(os.path.join(d, "code")) else "?"
    rouge = rouge or cas == 0 or echecs > 0 or code != "0"
    lignes.append("%s : %d opération(s), %d en échec, code %s%s" % (http, cas, echecs, code, (" (" + m.group(1).strip() + ")") if m else ""))
manquants = [h for h in attendus if h not in vus]
rouge = rouge or bool(manquants) or not lignes
for h in manquants:
    print("  ✗ %s : aucun passage" % h)
print("fuzz : %s %s — harness/rapports/fuzz/, %s s" % ("🔴" if rouge else "🟢", " ; ".join(lignes) or "aucun passage", duree))
sys.exit(1 if rouge else 0)
PY
