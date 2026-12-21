#!/usr/bin/env bash
# Gate `k8s` : le kit tourne sur un k3s jetable (k3d) monté comme Sluis, et il y tient ses promesses.
#
#   1. cluster neuf : CloudNativePG et OpenBao (raft) par Helm, versions épinglées
#      (deploiement/k8s/versions.env) ; zones « production » et « confiance » par Kustomize ;
#   2. OpenBao amorcé depuis le dépôt (clés age temporaires), migration en Job, application ;
#   3. smoke complet en HTTPS par Traefik (comptes créés par la commande d'opérateur, inscription
#      fermée) ; rien en clair dans la base métier ;
#   4. réseau fermé : un pod quelconque ne joint ni la base ni OpenBao ; un pod d'accès aux données
#      les joint, mais ne sort pas sur Internet ; un pod privilégié est refusé (Pod Security), un
#      conteneur de plus de 1 Go aussi (plafond de zone) ;
#   5. droit à l'effacement : la clé est détruite, le compte n'existe plus ;
#   6. perte totale du cluster de données : OpenBao et les deux bases détruits, tout se reconstruit
#      depuis le dépôt, les deux sauvegardes et UNE clé age.
# Le cluster est détruit en fin de gate, réussite ou échec. Lourd : à lancer sous le verrou commun.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
K="$ROOT/deploiement/k8s"
source "$K/versions.env"
source "$ROOT/harness/ensure-images.sh"; ensure_secrets_image
CLUSTER="${KIT_K8S_CLUSTER:-kit-actix-gate}"
PORT_BAO="${KIT_K8S_PORT_BAO:-18211}"
BASE="https://kit.localhost:8443"
export OPENBAO_ADDR="http://127.0.0.1:$PORT_BAO" OPENBAO_CLE=kit-actix

echecs=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; echecs=$((echecs + 1)); }
verifier() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (attendu « $2 », obtenu « $3 »)"; fi; }
alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }
fatal() { echo "  ✗ $1"; echo "[k8s] 🔴"; exit 1; }

PROJET="$(mktemp -d)"; T="$(mktemp -d)"; chmod 700 "$T"; pf=""
# Diagnostic conservé hors de $T (journaux de l'application, sans secret : le gate le vérifie) ;
# effacé si le gate est vert.
DIAG="$(mktemp -d "${TMPDIR:-/tmp}/e2e-k8s-diag.XXXX")"
export KUBECONFIG="$T/kubeconfig" KIT_PROJET="$PROJET" CURL_HOME="$T"
arreter_pf() { [ -n "$pf" ] && kill "$pf" 2>/dev/null; pf=""; return 0; }
nettoyer() {
  local code=$?
  # Le nettoyage va jusqu'au bout même si une commande échoue (sinon port-forward et cluster restent,
  # et le port-forward garde le verrou des gates lourds qu'il a hérité).
  set +e
  if [ "$code" -ne 0 ] && [ -s "$KUBECONFIG" ]; then
    local d="$DIAG"
    { kubectl get pods -A -o wide; kubectl get events -A --sort-by=.lastTimestamp | tail -40; } > "$d/cluster.txt" 2>&1
    kubectl -n kit-production logs deploy/kit-actix --all-containers --prefix --tail=200 > "$d/application.log" 2>&1
    kubectl -n kit-production logs deploy/kit-actix --previous --tail=50 > "$d/application-precedent.log" 2>&1
    echo "  (diagnostic conservé dans $d)"
  fi
  [ "$code" -eq 0 ] && rm -rf "$DIAG"
  arreter_pf
  pkill -f "port-forward pod/openbao-0 $PORT_BAO:8200" 2>/dev/null
  for _ in 1 2 3; do
    k3d cluster delete "$CLUSTER" >/dev/null 2>&1
    k3d cluster list -o json 2>/dev/null | jq -e --arg c "$CLUSTER" 'any(.[]; .name == $c)' >/dev/null || break
    sleep 5
  done
  k3d cluster list -o json 2>/dev/null | jq -e --arg c "$CLUSTER" 'any(.[]; .name == $c)' >/dev/null \
    && echo "  ✗ le cluster $CLUSTER n'a pas pu être détruit : k3d cluster delete $CLUSTER"
  rm -rf "$PROJET" "$T"
}
trap nettoyer EXIT
chmod 755 "$PROJET"; mkdir -p "$PROJET/secrets"
k3d cluster delete "$CLUSTER" >/dev/null 2>&1 || true

echo "[0. construction : binaires release et image d'exécution]"
bash "$ROOT/deploiement/alwaysdata/construire.sh" >/dev/null
cp "$K/image/Dockerfile" "$ROOT/deploiement/alwaysdata/dist/Dockerfile"
docker build -q --build-arg RUNTIME_IMAGE="$RUNTIME_IMAGE" -t kit-actix:k8s "$ROOT/deploiement/alwaysdata/dist" >/dev/null
rm -f "$ROOT/deploiement/alwaysdata/dist/Dockerfile"
ok "image kit-actix:k8s (distroless, non-root)"
# Plancher « vulnérabilités conteneur » (skills/gates.md, foyer#56) : l'image livrée est scannée
# avant d'entrer dans le cluster ; rouge sur une faille critique ou haute qui a un correctif (les
# autres vont au rapport de jalon). Trivy lit une archive de l'image, sans accès au socket Docker.
TRIVY="${PLANCHER_TRIVY:-aquasec/trivy:0.74.0@sha256:62b1e65e8869bc4b4c6aa4fa2b21595256c7c2f6018a9d9ad61caf87187c1969}"
docker save kit-actix:k8s -o "$T/image.tar"
cp "$K/trivyignore.yaml" "$T/trivyignore.yaml"
chmod 644 "$T/image.tar" "$T/trivyignore.yaml"
if docker run --rm -e HOME=/tmp -v foyer-trivy-cache:/cache -v "$T":/in:ro "$TRIVY" image --quiet --cache-dir /cache \
     --input /in/image.tar --severity CRITICAL,HIGH --ignore-unfixed --ignorefile /in/trivyignore.yaml \
     --exit-code 1 --format table > "$T/trivy-image.txt" 2>&1; then
  ok "image scannée (Trivy) : aucune faille critique ou haute corrigeable hors exception datée ($K/trivyignore.yaml)"
else
  tail -30 "$T/trivy-image.txt"; fatal "image : faille critique ou haute avec correctif (plancher, Trivy)"
fi
rm -f "$T/image.tar"

echo "[1. cluster neuf, briques tierces, zones]"
k3d cluster create "$CLUSTER" --config "$K/k3d.yaml" --image "$K3S_IMAGE" \
  --kubeconfig-update-default=false --kubeconfig-switch-context=false --wait > "$T/k3d.log" 2>&1 \
  || { tail -20 "$T/k3d.log"; fatal "création du cluster"; }
k3d kubeconfig get "$CLUSTER" > "$KUBECONFIG"; chmod 600 "$KUBECONFIG"
k3d image import kit-actix:k8s -c "$CLUSTER" > "$T/import.log" 2>&1 || { tail "$T/import.log"; fatal "import de l'image"; }
helm install cnpg cloudnative-pg --repo https://cloudnative-pg.github.io/charts --version "$CNPG_CHART_VERSION" \
  -n cnpg-system --create-namespace -f "$K/helm/cnpg.values.yaml" --wait --timeout 5m > "$T/cnpg.log" 2>&1 \
  || { tail "$T/cnpg.log"; fatal "opérateur CNPG"; }
ok "opérateur CloudNativePG $CNPG_CHART_VERSION"

# Les zones et OpenBao : rejoués tels quels pour la reconstruction (étape 6).
monter_donnees() {
  kubectl apply -k "$K/zones/confiance" > "$T/zones.log" && kubectl apply -k "$K/zones/production" >> "$T/zones.log" \
    || { cat "$T/zones.log"; return 1; }
  helm upgrade --install openbao openbao --repo https://openbao.github.io/openbao-helm --version "$OPENBAO_CHART_VERSION" \
    -n kit-confiance -f "$K/helm/openbao.values.yaml" > "$T/openbao.log" 2>&1 || { tail "$T/openbao.log"; return 1; }
  kubectl -n kit-production wait cluster/kit-pg --for=condition=Ready --timeout=6m >/dev/null \
    && kubectl -n kit-confiance wait cluster/kit-pg-cles --for=condition=Ready --timeout=6m >/dev/null \
    || { kubectl get pods -A; return 1; }
  # OpenBao démarre scellé, donc jamais « prêt » : on attend qu'il tourne.
  for _ in $(seq 1 120); do
    [ "$(kubectl -n kit-confiance get pod openbao-0 -o jsonpath='{.status.phase}' 2>/dev/null)" = Running ] && break; sleep 2
  done
  arreter_pf
  kubectl -n kit-confiance port-forward pod/openbao-0 "$PORT_BAO:8200" > "$T/pf.log" 2>&1 & pf=$!
  for _ in $(seq 1 60); do curl -s -o /dev/null "$OPENBAO_ADDR/v1/sys/seal-status" && return 0; sleep 1; done
  cat "$T/pf.log"; return 1
}
# Secrets de l'application, posés hors du dépôt : accès AppRole, coffre de clés (autre zone).
poser_secrets() {
  kubectl -n kit-production create secret generic kit-openbao-acces --from-env-file="$PROJET/.secrets/openbao-app.env" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  local u p
  u=$(kubectl -n kit-confiance get secret kit-pg-cles-app -o jsonpath='{.data.username}' | base64 -d)
  p=$(kubectl -n kit-confiance get secret kit-pg-cles-app -o jsonpath='{.data.password}' | base64 -d | jq -Rr @uri)
  printf 'uri=postgresql://%s:%s@kit-pg-cles-rw.kit-confiance.svc:5432/kit_actix_cles\n' "$u" "$p" > "$T/cles.env"
  kubectl -n kit-production create secret generic kit-cles-acces --from-env-file="$T/cles.env" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  rm -f "$T/cles.env"
  # Clé du second facteur (ADR-009) : tirée une fois, jamais remplacée (les facteurs enrôlés en dépendent).
  if ! kubectl -n kit-production get secret kit-mfa >/dev/null 2>&1; then
    printf 'cle=%s\n' "$(alea 32)" > "$T/mfa.env"
    kubectl -n kit-production create secret generic kit-mfa --from-env-file="$T/mfa.env" >/dev/null
    rm -f "$T/mfa.env"
  fi
}
monter_donnees || fatal "zones, bases et OpenBao"
ok "zones production et confiance, deux bases CNPG, OpenBao en raft (scellé)"

echo "[2. OpenBao amorcé depuis le dépôt, migration, application]"
eval "$("$ROOT/harness/secrets/cles-temporaires.sh" 2>/dev/null)"; unset SOPS_AGE_KEY_FILE
ID_A="$PROJET/.secrets/age-temporaire/a1.txt"; ID_SECOURS="$PROJET/.secrets/age-temporaire/b1.txt"
"$ROOT/harness/secrets/cle-maitresse.sh" creer >/dev/null
SOPS_AGE_KEY_FILE="$ID_A" "$ROOT/harness/secrets/coffre-serveur.sh" amorcer > "$T/amorcage.log" 2>&1 \
  || { cat "$T/amorcage.log"; fatal "amorçage d'OpenBao"; }
verifier "clé maîtresse et clé d'index importées du dépôt" 2 \
  "$(grep -cE 'kit-actix v1 importée|kit-actix-index importée \(hmac\)' "$T/amorcage.log" || true)"
poser_secrets
# Certificat de test : une autorité jetable, que seul ce gate reconnaît (.curlrc de $CURL_HOME).
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj "/CN=autorite-de-test" \
  -keyout "$T/ca.key" -out "$T/ca.pem" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=kit.localhost" \
  -keyout "$T/tls.key" -out "$T/tls.csr" 2>/dev/null
printf 'subjectAltName=DNS:kit.localhost\n' > "$T/san.ext"
openssl x509 -req -in "$T/tls.csr" -CA "$T/ca.pem" -CAkey "$T/ca.key" -CAcreateserial -days 1 \
  -extfile "$T/san.ext" -out "$T/tls.crt" 2>/dev/null
kubectl -n kit-production create secret tls kit-tls --cert="$T/tls.crt" --key="$T/tls.key" >/dev/null
printf 'cacert = "%s"\n' "$T/ca.pem" > "$T/.curlrc"
export CONNEXION_CA="$T/ca.pem"   # la même autorité pour harness/connexion.py (second facteur, ADR-009)

# Un pod de l'application qui a redémarré fait échouer le gate ; la cause (lastState, événements)
# est conservée dans le diagnostic.
controler_redemarrages() {
  local etat
  etat=$(kubectl -n kit-production get pods -l app.kubernetes.io/name=kit-actix -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.containerStatuses[0].restartCount}{" "}{.status.containerStatuses[0].lastState.terminated.reason}{"\n"}{end}')
  echo "$etat" > "$DIAG/redemarrages-$1.txt"
  local fautifs; fautifs=$(awk '$2 > 0' <<<"$etat")
  if [ -n "$fautifs" ]; then
    kubectl -n kit-production describe pods -l app.kubernetes.io/name=kit-actix > "$DIAG/describe-$1.txt" 2>&1
    kubectl -n kit-production logs deploy/kit-actix --previous --tail=50 > "$DIAG/precedent-$1.log" 2>&1
  fi
  verifier "aucun redémarrage de l'application ($1)" "" "$fautifs"
}
deployer_app() {
  kubectl -n kit-production delete job kit-actix-migration --ignore-not-found >/dev/null
  kubectl apply -k "$K/application/dev" > "$T/app.log" || { cat "$T/app.log"; return 1; }
  kubectl -n kit-production wait job/kit-actix-migration --for=condition=Complete --timeout=3m >/dev/null \
    || { kubectl -n kit-production logs job/kit-actix-migration; return 1; }
  kubectl -n kit-production rollout restart deploy/kit-actix >/dev/null
  kubectl -n kit-production rollout status deploy/kit-actix --timeout=3m >/dev/null \
    || { kubectl -n kit-production logs deploy/kit-actix --tail=20; return 1; }
  sante_stable
}
# L'ancien pod doit avoir disparu (Traefik le garde sinon en amont : 502), les sondes jetables aussi
# (leur départ fait resynchroniser les règles réseau par kube-router), puis cinq réponses saines
# d'affilée.
sante_stable() {
  for _ in $(seq 1 60); do
    [ -z "$(kubectl -n kit-production get pods -l kit.foyer/sonde=oui --no-headers 2>/dev/null)" ] && break; sleep 1
  done
  local voulu; voulu=$(kubectl -n kit-production get deploy kit-actix -o jsonpath='{.spec.replicas}')
  for _ in $(seq 1 90); do
    [ "$(kubectl -n kit-production get pods -l app.kubernetes.io/name=kit-actix --no-headers 2>/dev/null | wc -l)" -eq "$voulu" ] && break; sleep 1
  done
  local suite=0
  for _ in $(seq 1 90); do
    if curl -sf -o /dev/null "$BASE/api/health"; then suite=$((suite + 1)); [ $suite -ge 5 ] && return 0; else suite=0; fi; sleep 1
  done
  echo "  (Traefik ne sert pas $BASE de façon stable)"; return 1
}
deployer_app || fatal "déploiement de l'application"
verifier "la migration a posé les deux schémas" 1 "$(kubectl -n kit-production logs job/kit-actix-migration | grep -c 'coffre de clés : schéma à jour' || true)"
verifier "santé en HTTPS par Traefik" ok "$(curl -s "$BASE/api/health" | jq -r .status)"

echo "[3. smoke complet, inscription fermée, rien en clair]"
EMAIL_A="a@exemple.test"; MDP_A="$(alea)"; EMAIL_B="b@exemple.test"; MDP_B="$(alea)"
accounts() { kubectl -n kit-production exec -i deploy/kit-actix -c server -- /app/accounts "$@"; }
printf '%s\n' "$MDP_A" | accounts create "$EMAIL_A" >/dev/null && printf '%s\n' "$MDP_B" | accounts create "$EMAIL_B" >/dev/null \
  || fatal "création des comptes du smoke"
if E2E_BASE_URL="$BASE" E2E_EMAIL_A="$EMAIL_A" E2E_PASSWORD_A="$MDP_A" E2E_EMAIL_B="$EMAIL_B" E2E_PASSWORD_B="$MDP_B" \
  E2E_2FA_DIR="$T" bash "$ROOT/harness/e2e-smoke.sh" > "$T/smoke.log" 2>&1; then ok "e2e-smoke contre le cluster"; else tail -25 "$T/smoke.log"; ko "e2e-smoke contre le cluster"; fi

sql() {  # sql <namespace> <cluster> <base> <requête> : en superutilisateur, dans le pod de la base
  kubectl -n "$1" exec -i "$2-1" -c postgres -- psql -U postgres -d "$3" -tAc "$4"
}
JSON=(-H 'Content-Type: application/json')
identifiants() { printf '{"email":"%s","password":"%s"}' "$2" "$3" > "$T/$1.json"; }
session() {
  # Connexion complète, second facteur compris (harness/connexion.py, ADR-009) : l'état du facteur
  # reste à côté des identifiants ($T/$1.json.2fa). Affiche 200, ou le code HTTP du refus.
  if CONNEXION_POSES="$T/$1.poses" python3 -I -B "$ROOT/harness/connexion.py" session "$BASE" "$T/$1.json" > "$T/$1.sortie" 2> "$T/$1.refus"; then
    sed -n 1p "$T/$1.sortie" > "$T/$1.cookie"; sed -n 2p "$T/$1.sortie" > "$T/$1.csrf"; echo 200
  else
    sed -n 's/.*→ \([0-9]*\).*/\1/p' "$T/$1.refus" | grep . || echo refus   # le code HTTP du refus
  fi
}
auth() { curl -s -H "@$T/$1.cookie" -H "@$T/$1.csrf" "${@:2}"; }
titres() { auth "$1" "$BASE/api/todos" | jq -r '[.items[].title] | sort | join(",")'; }
creer() { auth "$1" -o /dev/null -w '%{http_code}' -X POST "$BASE/api/todos" "${JSON[@]}" -d "{\"title\":\"$2\"}"; }
identifiants a "$EMAIL_A" "$MDP_A"; identifiants b "$EMAIL_B" "$MDP_B"
verifier "sessions A et B, cookies __Host- en HTTPS" "200 200 2" "$(session a) $(session b) $(grep -cE '__Host-todo_(session|csrf)=[^;]' "$T/a.poses" || true)"
verifier "A et B écrivent" "201 201" "$(creer a secret-a1) $(creer b secret-b1)"
verifier "chacun relit les siens" "secret-a1 secret-b1" "$(titres a) $(titres b)"
verifier "base métier : ni titre ni courriel en clair" "0 0" \
  "$(sql kit-production kit-pg kit_actix_app "SELECT count(*) FROM todos WHERE title LIKE '%secret%'") $(sql kit-production kit-pg kit_actix_app "SELECT count(*) FROM accounts WHERE email LIKE '%@%' OR email_index LIKE '%@%'")"
verifier "CNPG : todos sous politique de ligne forcée, deux todos lus par le superutilisateur (ADR-008)" "t 2" \
  "$(sql kit-production kit-pg kit_actix_app "SELECT relrowsecurity AND relforcerowsecurity FROM pg_class WHERE oid = 'todos'::regclass") $(sql kit-production kit-pg kit_actix_app "SELECT count(*) FROM todos")"

echo "[4. réseau fermé, Pod Security « restricted »]"
# sonde <nom> <oui|non : étiquette d'accès aux données> <commande sh> : rend la sortie du pod.
sonde() {
  local etiquettes='{"kit.foyer/sonde":"oui"}'
  [ "$2" = oui ] && etiquettes='{"kit.foyer/sonde":"oui","kit.foyer/acces-donnees":"oui"}'
  jq -n --arg nom "$1" --arg image "$CURL_IMAGE" --arg cmd "$3" --argjson etiquettes "$etiquettes" '{
    apiVersion: "v1", kind: "Pod",
    metadata: {name: $nom, namespace: "kit-production", labels: $etiquettes},
    spec: {restartPolicy: "Never", automountServiceAccountToken: false,
      securityContext: {runAsNonRoot: true, runAsUser: 100, seccompProfile: {type: "RuntimeDefault"}},
      containers: [{name: "sonde", image: $image, command: ["sh", "-c", $cmd],
        securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: ["ALL"]}}}]}}' \
    | kubectl apply -f - >/dev/null
  kubectl -n kit-production wait "pod/$1" --for=jsonpath='{.status.phase}'=Succeeded --timeout=2m >/dev/null 2>&1 || true
  kubectl -n kit-production logs "$1" 2>/dev/null
  kubectl -n kit-production delete pod "$1" --wait=false >/dev/null 2>&1 || true
}
IP_PG=$(kubectl -n kit-production get svc kit-pg-rw -o jsonpath='{.spec.clusterIP}')
IP_BAO=$(kubectl -n kit-confiance get svc openbao -o jsonpath='{.spec.clusterIP}')
# curl : 28 (paquets jetés) ou 7 (rejet du contrôleur de NetworkPolicy de k3s) = bloqué ; 0, 52, 56
# = la connexion a abouti. La sonde attend d'abord que les règles de sa nouvelle IP soient posées
# (kube-router les synchronise en quelques secondes) : sans cela, une IP neuve n'est pas filtrée.
SONDES="sleep 20; curl -s -o /dev/null -m 4 http://$IP_PG:5432/; printf 'pg=%s ' \$?; curl -s -o /dev/null -m 4 http://$IP_BAO:8200/v1/sys/health; printf 'bao=%s ' \$?"
bloque() { sed -E 's/=(7|28)( |$)/=bloqué\2/g'; }
verifier "un pod quelconque ne joint ni la base ni OpenBao" "pg=bloqué bao=bloqué" "$(sonde sonde-intrus non "$SONDES" | xargs | bloque)"
sortie=$(sonde sonde-donnees oui "$SONDES; curl -s -o /dev/null -m 4 https://1.1.1.1/; printf 'internet=%s' \$?" | xargs | bloque)
case "$sortie" in
  *"pg=bloqué"*|*"bao=bloqué"*|*"pg= "*|"") ko "un pod d'accès aux données joint base et OpenBao (obtenu « $sortie »)" ;;
  *) ok "un pod d'accès aux données joint base et OpenBao ($sortie)" ;;
esac
verifier "il ne sort pas sur Internet" "internet=bloqué" "$(echo "$sortie" | grep -o 'internet=[^ ]*')"
refus=$(jq -n '{apiVersion:"v1",kind:"Pod",metadata:{name:"privilegie",namespace:"kit-production"},
  spec:{containers:[{name:"c",image:"busybox",securityContext:{privileged:true}}]}}' | kubectl apply -f - 2>&1 || true)
verifier "un pod privilégié est refusé à l'admission" 1 "$(echo "$refus" | grep -c 'violates PodSecurity' || true)"
gourmand=$(jq -n --arg image "$CURL_IMAGE" '{apiVersion:"v1",kind:"Pod",metadata:{name:"gourmand",namespace:"kit-production"},
  spec:{automountServiceAccountToken:false,securityContext:{runAsNonRoot:true,runAsUser:100,seccompProfile:{type:"RuntimeDefault"}},
    containers:[{name:"c",image:$image,resources:{limits:{memory:"2Gi"}},
      securityContext:{allowPrivilegeEscalation:false,readOnlyRootFilesystem:true,capabilities:{drop:["ALL"]}}}]}}' \
  | kubectl apply -f - 2>&1 || true)
verifier "un conteneur au-delà de 1 Go est refusé (plafond de zone)" 1 "$(echo "$gourmand" | grep -c 'maximum memory usage per Container is 1Gi' || true)"

sante_stable || ko "service instable après les sondes réseau"
echo "[5. droit à l'effacement]"
verifier "DELETE /api/auth/me depuis la session de A" 200 \
  "$(auth a -o /dev/null -w '%{http_code}' -X DELETE "$BASE/api/auth/me" "${JSON[@]}" -d '{"confirmation":"effacer mon compte"}')"
verifier "destruction de la clé journalisée" 1 "$(sql kit-confiance kit-pg-cles kit_actix_cles "SELECT count(*) FROM destructions WHERE motif = 'effacement'")"
# Un 502 vient de Traefik qui ne joint pas le pod (resynchronisation réseau de kube-router), pas de
# l'application : on le rejoue, et on le note dans le diagnostic. Tout autre code compte tel quel.
session_passerelle() {
  local c i
  for i in 1 2 3 4 5; do
    c="$(session "$1")"; [ "$c" != 502 ] && break
    echo "502 de la passerelle sur la session $1 (essai $i)" >> "$DIAG/passerelle.txt"; sleep 2
  done
  echo "$c"
}
verifier "A ne se reconnecte plus, B continue" "401 200" "$(session_passerelle a) $(session_passerelle b)"

# Journaux du pod de l'étape 2 à 5, avant que l'étape 6 ne le remplace.
kubectl -n kit-production logs deploy/kit-actix --tail=-1 > "$DIAG/application-etapes-2-5.log" 2>&1 || true
kubectl -n kit-production get pods -o wide > "$DIAG/pods-etape-5.txt" 2>&1 || true
controler_redemarrages "avant la perte totale"
echo "[6. perte totale : tout se reconstruit depuis les sauvegardes et une seule clé age]"
kubectl -n kit-production exec kit-pg-1 -c postgres -- pg_dump -U postgres -Fc kit_actix_app > "$T/metier.dump"
kubectl -n kit-confiance exec kit-pg-cles-1 -c postgres -- pg_dump -U postgres -Fc kit_actix_cles > "$T/cles.dump"
[ -s "$T/metier.dump" ] && [ -s "$T/cles.dump" ] && ok "sauvegardes des deux bases" || ko "sauvegardes des deux bases"
kubectl -n kit-production scale deploy/kit-actix --replicas=0 >/dev/null
arreter_pf
helm uninstall openbao -n kit-confiance --wait > /dev/null
kubectl -n kit-confiance delete pvc data-openbao-0 --wait=true >/dev/null
kubectl -n kit-production delete cluster kit-pg --wait=true >/dev/null
kubectl -n kit-confiance delete cluster kit-pg-cles --wait=true >/dev/null
for _ in $(seq 1 60); do
  [ -z "$(kubectl get pvc -n kit-production -l cnpg.io/cluster=kit-pg -o name; kubectl get pvc -n kit-confiance -o name)" ] && break; sleep 2
done
verifier "plus rien : ni OpenBao, ni bases, ni volumes" "" "$(kubectl get pvc -n kit-production -o name; kubectl get pvc -n kit-confiance -o name)"
monter_donnees || fatal "remontée des zones"
SOPS_AGE_KEY_FILE="$ID_SECOURS" "$ROOT/harness/secrets/coffre-serveur.sh" reconstruire > "$T/reprise.log" 2>&1 \
  || { cat "$T/reprise.log"; fatal "reconstruction d'OpenBao"; }
verifier "OpenBao reconstruit par une seule clé age de secours" 2 \
  "$(grep -cE 'kit-actix v1 importée|kit-actix-index importée \(hmac\)' "$T/reprise.log" || true)"
kubectl -n kit-production exec -i kit-pg-1 -c postgres -- pg_restore -U postgres --no-owner --role=kit_actix_app -d kit_actix_app < "$T/metier.dump"
kubectl -n kit-confiance exec -i kit-pg-cles-1 -c postgres -- pg_restore -U postgres --no-owner --role=kit_actix_cles -d kit_actix_cles < "$T/cles.dump"
poser_secrets
kubectl -n kit-production scale deploy/kit-actix --replicas=1 >/dev/null
deployer_app || fatal "redéploiement après reconstruction"
verifier "B se reconnecte et relit son todo" "200 secret-b1" "$(session b) $(titres b)"
verifier "A, effacé, reste effacé" 401 "$(session a)"
verifier "B écrit à nouveau" 201 "$(creer b secret-b2)"

controler_redemarrages "après reconstruction"
journaux=$(kubectl -n kit-production logs deploy/kit-actix --tail=-1 2>/dev/null; cat "$T"/*.log)
for s in "$MDP_A" "$MDP_B" "secret-a1"; do
  if grep -qF -- "$s" <<<"$journaux"; then ko "un secret ou une donnée apparaît dans les journaux"; break; fi
done

if [ "$echecs" -eq 0 ]; then echo "[k8s] 🟢"; else echo "[k8s] 🔴 $echecs échec(s)"; exit 1; fi
