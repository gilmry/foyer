#!/usr/bin/env bash
# Gate `k8s` (ADR-006) : le kit tourne sur un k3s jetable (k3d) monté comme Sluis, et il y tient ses
# promesses. Même gate que kit-actix et kit-fastapi, rapporté à PHP et MySQL.
#
#   0. image d'exécution : la version construite comme pour l'hébergement infogéré (vendor/ sans
#      dépendances de dev, cache du noyau préchauffé) sur FrankenPHP, non-root, sans shell, scannée
#      par Trivy (rouge sur une faille critique ou haute corrigeable hors exception datée) ;
#   1. cluster neuf : OpenBao (raft) par Helm, version épinglée (deploiement/k8s/versions.env) ;
#      zones « production » et « confiance » par Kustomize, une base MySQL dans chacune ;
#   2. OpenBao amorcé depuis le dépôt (clés age temporaires), comptes des bases, migration des deux
#      bases en Job, application ;
#   3. smoke complet en HTTPS par Traefik (comptes créés par la commande d'opérateur, inscription
#      fermée, second facteur exigé) ; rien en clair dans la base métier ; seconde barrière sur la
#      base du cluster : le login de l'application n'a aucun droit sur la base entière, la vue est
#      DEFINER en CASCADED CHECK OPTION, une requête sans propriétaire ne voit rien ;
#   4. réseau fermé : un pod quelconque ne joint ni la base ni OpenBao ; un pod d'accès aux données
#      les joint, mais ne sort pas sur Internet ; un pod privilégié est refusé (Pod Security), un
#      conteneur de plus de 1 Go aussi (plafond de zone) ;
#   5. droit à l'effacement : la clé est détruite, le compte n'existe plus ;
#   6. perte totale du cluster de données : OpenBao et les deux bases détruits, tout se reconstruit
#      depuis le dépôt, les deux sauvegardes et UNE clé age ; la seconde barrière tient encore.
# Le cluster est détruit en fin de gate, réussite ou échec. Lourd : à lancer sous le verrou commun.
# `KIT_K8S=0 bash harness/ci.sh` le saute, et le dit (architecture Sluis non prouvée).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
K="$ROOT/deploiement/k8s"
source "$K/versions.env"
source "$ROOT/harness/ensure-images.sh"; ensure_php_image; ensure_secrets_image
CLUSTER="${KIT_K8S_CLUSTER:-kit-php-gate}"
PORT_BAO="${KIT_K8S_PORT_BAO:-18214}"
BASE="https://kit.localhost:8445"   # = k3d.yaml et KIT_PUBLIC_URL (application/base)
export OPENBAO_ADDR="http://127.0.0.1:$PORT_BAO" OPENBAO_CLE=kit-php
APP=kit-php; DB_APP=kit_php_app; DB_MIG=kit_php_mig; DB_CLES=kit_php_cles

echecs=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; echecs=$((echecs + 1)); }
verifier() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (attendu « $2 », obtenu « $3 »)"; fi; }
alea() { head -c "${1:-18}" /dev/urandom | od -An -tx1 | tr -d ' \n'; }
fatal() { echo "  ✗ $1"; echo "[k8s] 🔴"; exit 1; }

PROJET="$(mktemp -d)"; T="$(mktemp -d)"; chmod 700 "$T"; pf=""
# Diagnostic conservé hors de $T (journaux de l'application, sans secret : le gate le vérifie) ;
# effacé si le gate est vert.
DIAG="$(mktemp -d "${TMPDIR:-/tmp}/e2e-k8s-php-diag.XXXX")"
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
    kubectl -n kit-production logs deploy/$APP --all-containers --prefix --tail=200 > "$d/application.log" 2>&1
    kubectl -n kit-production logs deploy/$APP --previous --tail=50 > "$d/application-precedent.log" 2>&1
    kubectl -n kit-production logs job/$APP-migration --all-containers --tail=50 > "$d/migration.log" 2>&1
    echo "  (diagnostic conservé dans $d)"
  fi
  [ "$code" -eq 0 ] && rm -rf "$DIAG"
  # Diagnostic à la main seulement : K8S_GARDER=1 laisse le cluster d'un passage rouge (à détruire :
  # k3d cluster delete kit-php-gate ; le kubeconfig est dans le dossier affiché, à effacer ensuite).
  if [ "$code" -ne 0 ] && [ "${K8S_GARDER:-0}" = 1 ]; then
    arreter_pf; rm -rf "$PROJET"; echo "  (cluster gardé, KUBECONFIG=$KUBECONFIG)"; return
  fi
  arreter_pf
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

echo "[0. construction : version et image d'exécution]"
# Le même chemin que deploiement/alwaysdata/deployer.sh : l'arbre versionné, sans configuration
# locale ni fichier caché, vendor/ sans dépendances de dev et cache du noyau préchauffé, construits
# dans l'image PHP du kit au chemin final (/app : le cache contient des chemins absolus).
V="$T/contexte/version"; mkdir -p "$V"
cp -R "$ROOT/public" "$ROOT/src" "$ROOT/bin" "$ROOT/database" "$ROOT/composer.json" "$ROOT/composer.lock" "$V/"
rm -f "$V/src/config.php"
find "$V" -mindepth 1 -name '.*' ! -name '.htaccess' -prune -exec rm -rf {} +
mkdir -p "$ROOT/var/composer-cache"
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e COMPOSER_CACHE_DIR=/cache -v "$ROOT/var/composer-cache":/cache \
  -v "$V":/app -w /app todo-kit-php:local sh -c \
  'composer install --no-dev --optimize-autoloader --no-interaction --no-progress && php bin/warmup.php' > "$T/construction.log" 2>&1 \
  || { tail -20 "$T/construction.log"; fatal "construction de la version (composer, préchauffage)"; }
chmod -R a+rX "$V"
cp "$K/image/Dockerfile" "$K/image/Caddyfile" "$T/contexte/"
docker build -q --build-arg RUNTIME_IMAGE="$RUNTIME_IMAGE" -t $APP:k8s "$T/contexte" > "$T/build.log" 2>&1 \
  || { tail -20 "$T/build.log"; fatal "image d'exécution"; }
rm -rf "$T/contexte"
verifier "image $APP:k8s : utilisateur non-root, sans shell" "65532:65532 absent" \
  "$(docker image inspect -f '{{.Config.User}}' $APP:k8s) $(docker run --rm --entrypoint /bin/sh $APP:k8s -c true >/dev/null 2>&1 && echo present || echo absent)"
verifier "PHP de l'image : pdo_mysql et sodium, erreurs non affichées" "pdo_mysql sodium 0" \
  "$(docker run --rm --network none $APP:k8s php -r 'echo implode(" ", array_values(array_intersect(["pdo_mysql", "sodium"], get_loaded_extensions()))), " ", (int) ini_get("display_errors");' 2>&1 | tail -1)"
# Plancher « vulnérabilités conteneur » (skills/gates.md, foyer#56) : l'image livrée est scannée
# avant d'entrer dans le cluster ; rouge sur une faille critique ou haute qui a un correctif (les
# autres vont au rapport de jalon). Trivy lit une archive de l'image, sans accès au socket Docker.
TRIVY="${PLANCHER_TRIVY:-aquasec/trivy:0.74.0@sha256:62b1e65e8869bc4b4c6aa4fa2b21595256c7c2f6018a9d9ad61caf87187c1969}"
docker save $APP:k8s -o "$T/image.tar"
cp "$K/trivyignore.yaml" "$T/trivyignore.yaml"
chmod 644 "$T/image.tar" "$T/trivyignore.yaml"
if docker run --rm -e HOME=/tmp -v foyer-trivy-cache:/cache -v "$T":/in:ro "$TRIVY" image --quiet --cache-dir /cache \
     --input /in/image.tar --severity CRITICAL,HIGH --ignore-unfixed --ignorefile /in/trivyignore.yaml \
     --exit-code 1 --format table > "$T/trivy-image.txt" 2>&1; then
  ok "image scannée (Trivy) : aucune faille critique ou haute corrigeable hors exception datée ($K/trivyignore.yaml)"
else
  cp "$T/trivy-image.txt" "$DIAG/trivy-image.txt"
  tail -40 "$T/trivy-image.txt"; fatal "image : faille critique ou haute avec correctif (plancher, Trivy)"
fi
rm -f "$T/image.tar"

echo "[1. cluster neuf, OpenBao, zones et bases]"
k3d cluster create "$CLUSTER" --config "$K/k3d.yaml" --image "$K3S_IMAGE" \
  --kubeconfig-update-default=false --kubeconfig-switch-context=false --wait > "$T/k3d.log" 2>&1 \
  || { tail -20 "$T/k3d.log"; fatal "création du cluster"; }
k3d kubeconfig get "$CLUSTER" > "$KUBECONFIG"; chmod 600 "$KUBECONFIG"
k3d image import $APP:k8s -c "$CLUSTER" > "$T/import.log" 2>&1 || { tail "$T/import.log"; fatal "import de l'image"; }

# Mots de passe des bases, tirés une fois par gate (ils survivent à la reconstruction : l'opérateur
# les garde hors du cluster, comme en vrai). Ils ne passent que par des fichiers de $T et l'entrée
# standard des clients, jamais par un argument.
(umask 077
 printf 'MYSQL_ROOT_PASSWORD=%s\n' "$(alea 24)" > "$T/root-metier.env"
 printf 'MYSQL_ROOT_PASSWORD=%s\n' "$(alea 24)" > "$T/root-cles.env"
 printf 'DB_HOST=kit-mysql\nDB_PORT=3306\nDB_NAME=todo\nDB_USER=%s\nDB_PASSWORD=%s\n' "$DB_APP" "$(alea 24)" > "$T/db.env"
 printf 'DB_MIGRATIONS_USER=%s\nDB_MIGRATIONS_PASSWORD=%s\n' "$DB_MIG" "$(alea 24)" > "$T/db-migrations.env"
 printf 'CLES_DB_HOST=kit-mysql-cles.kit-confiance.svc\nCLES_DB_PORT=3306\nCLES_DB_NAME=todo_cles\nCLES_DB_USER=%s\nCLES_DB_PASSWORD=%s\n' "$DB_CLES" "$(alea 24)" > "$T/cles.env"
 printf 'KIT_SECRET=%s\nTODO_MFA_KEY=%s\n' "$(alea 32)" "$(alea 32)" > "$T/instance.env")
valeur() { sed -n "s/^$2=//p" "$T/$1"; }

# sql <namespace> <pod> [base] : la requête lue sur l'entrée standard, en root, dans le pod de la
# base (le mot de passe root est dans l'environnement du conteneur, pas dans la commande).
sql() {
  kubectl -n "$1" exec -i "$2" -c mysql -- sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot -N -B '"${3:-}" 2>/dev/null
}
# sql_app <requête> : sous le login de l'application, par le réseau du pod (mot de passe lu sur
# l'entrée standard).
sql_app() {
  valeur db.env DB_PASSWORD | kubectl -n kit-production exec -i kit-mysql-0 -c mysql -- \
    sh -c 'read -r p; MYSQL_PWD="$p" exec mysql -h127.0.0.1 -u'"$DB_APP"' -N -B todo -e "$0"' "$1" 2>/dev/null
}

# Les zones, les bases et OpenBao : rejoués tels quels pour la reconstruction (étape 6).
monter_donnees() {
  kubectl apply -f "$K/zones/confiance/namespace.yaml" -f "$K/zones/production/namespace.yaml" > "$T/zones.log" || return 1
  kubectl -n kit-production create secret generic kit-mysql-root --from-env-file="$T/root-metier.env" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl -n kit-confiance create secret generic kit-mysql-cles-root --from-env-file="$T/root-cles.env" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl apply -k "$K/zones/confiance" >> "$T/zones.log" && kubectl apply -k "$K/zones/production" >> "$T/zones.log" \
    || { cat "$T/zones.log"; return 1; }
  helm upgrade --install openbao openbao --repo https://openbao.github.io/openbao-helm --version "$OPENBAO_CHART_VERSION" \
    -n kit-confiance -f "$K/helm/openbao.values.yaml" > "$T/openbao.log" 2>&1 || { tail "$T/openbao.log"; return 1; }
  kubectl -n kit-production rollout status statefulset/kit-mysql --timeout=6m >/dev/null \
    && kubectl -n kit-confiance rollout status statefulset/kit-mysql-cles --timeout=6m >/dev/null \
    || { kubectl get pods -A; return 1; }
  # Prêt au sens TCP ; on attend en plus que root réponde (fin de l'initialisation du volume).
  local z p
  for z in "kit-production kit-mysql-0" "kit-confiance kit-mysql-cles-0"; do
    for _ in $(seq 1 90); do
      [ "$(echo 'SELECT 1' | sql $z)" = 1 ] && break; sleep 2
    done
    [ "$(echo 'SELECT 1' | sql $z)" = 1 ] || { echo "  (la base $z ne répond pas)"; return 1; }
  done
  # Comptes sans SUPER (ADR-004) : les migrations détiennent `todo` (et GRANT OPTION sur elle seule),
  # le login de l'application n'y a rien hors ce que bin/migrate.php lui accorde ; le coffre a son
  # propre login, dans l'autre zone.
  { printf "CREATE DATABASE IF NOT EXISTS todo CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;\n"
    printf "CREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\n" "$DB_APP" "$(valeur db.env DB_PASSWORD)"
    printf "CREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\n" "$DB_MIG" "$(valeur db-migrations.env DB_MIGRATIONS_PASSWORD)"
    printf "GRANT ALL PRIVILEGES ON todo.* TO '%s'@'%%' WITH GRANT OPTION;\n" "$DB_MIG"
  } | sql kit-production kit-mysql-0 || return 1
  { printf "CREATE DATABASE IF NOT EXISTS todo_cles CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;\n"
    printf "CREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\n" "$DB_CLES" "$(valeur cles.env CLES_DB_PASSWORD)"
    printf "GRANT ALL PRIVILEGES ON todo_cles.* TO '%s'@'%%';\n" "$DB_CLES"
  } | sql kit-confiance kit-mysql-cles-0 || return 1
  # OpenBao démarre scellé, donc jamais « prêt » : on attend qu'il tourne.
  for _ in $(seq 1 120); do
    [ "$(kubectl -n kit-confiance get pod openbao-0 -o jsonpath='{.status.phase}' 2>/dev/null)" = Running ] && break; sleep 2
  done
  arreter_pf
  kubectl -n kit-confiance port-forward pod/openbao-0 "$PORT_BAO:8200" > "$T/pf.log" 2>&1 & pf=$!
  for _ in $(seq 1 60); do curl -s -o /dev/null "$OPENBAO_ADDR/v1/sys/seal-status" && return 0; sleep 1; done
  cat "$T/pf.log"; return 1
}
# Secrets de l'application, posés hors du dépôt : accès AppRole, login de l'application, compte des
# migrations (Job seulement), coffre de clés (autre zone), clés de l'instance.
poser_secrets() {
  local nom fichier
  for nom in "kit-openbao-acces:$PROJET/.secrets/openbao-app.env" "$APP-db:$T/db.env" \
             "$APP-db-migrations:$T/db-migrations.env" "kit-cles-acces:$T/cles.env" "$APP-cles-instance:$T/instance.env"; do
    fichier="${nom#*:}"; nom="${nom%%:*}"
    kubectl -n kit-production create secret generic "$nom" --from-env-file="$fichier" \
      --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  done
}
monter_donnees || fatal "zones, bases et OpenBao"
ok "zones production et confiance, deux bases MySQL, OpenBao en raft (scellé)"

echo "[2. OpenBao amorcé depuis le dépôt, migration, application]"
eval "$("$ROOT/harness/secrets/cles-temporaires.sh" 2>/dev/null)"; unset SOPS_AGE_KEY_FILE
ID_A="$PROJET/.secrets/age-temporaire/a1.txt"; ID_SECOURS="$PROJET/.secrets/age-temporaire/b1.txt"
"$ROOT/harness/secrets/cle-maitresse.sh" creer >/dev/null
SOPS_AGE_KEY_FILE="$ID_A" "$ROOT/harness/secrets/coffre-serveur.sh" amorcer > "$T/amorcage.log" 2>&1 \
  || { cat "$T/amorcage.log"; fatal "amorçage d'OpenBao"; }
verifier "clé maîtresse et clé d'index importées du dépôt" 2 \
  "$(grep -cE "$OPENBAO_CLE v1 importée|$OPENBAO_CLE-index importée \(hmac\)" "$T/amorcage.log" || true)"
poser_secrets
# Certificat de test : une autorité jetable, que seul ce gate reconnaît (.curlrc de $CURL_HOME pour
# curl, CONNEXION_CA pour harness/connexion.py, qui résout aussi kit.localhost sur la boucle locale).
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj "/CN=autorite-de-test" \
  -keyout "$T/ca.key" -out "$T/ca.pem" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=kit.localhost" \
  -keyout "$T/tls.key" -out "$T/tls.csr" 2>/dev/null
printf 'subjectAltName=DNS:kit.localhost\n' > "$T/san.ext"
openssl x509 -req -in "$T/tls.csr" -CA "$T/ca.pem" -CAkey "$T/ca.key" -CAcreateserial -days 1 \
  -extfile "$T/san.ext" -out "$T/tls.crt" 2>/dev/null
kubectl -n kit-production create secret tls kit-tls --cert="$T/tls.crt" --key="$T/tls.key" >/dev/null
printf 'cacert = "%s"\n' "$T/ca.pem" > "$T/.curlrc"
export CONNEXION_CA="$T/ca.pem"

# Un pod de l'application qui a redémarré fait échouer le gate ; la cause (lastState, événements)
# est conservée dans le diagnostic.
controler_redemarrages() {
  local etat
  etat=$(kubectl -n kit-production get pods -l app.kubernetes.io/name=$APP -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.containerStatuses[0].restartCount}{" "}{.status.containerStatuses[0].lastState.terminated.reason}{"\n"}{end}')
  echo "$etat" > "$DIAG/redemarrages-$1.txt"
  local fautifs; fautifs=$(awk '$2 > 0' <<<"$etat")
  if [ -n "$fautifs" ]; then
    kubectl -n kit-production describe pods -l app.kubernetes.io/name=$APP > "$DIAG/describe-$1.txt" 2>&1
    kubectl -n kit-production logs deploy/$APP --previous --tail=50 > "$DIAG/precedent-$1.log" 2>&1
  fi
  verifier "aucun redémarrage de l'application ($1)" "" "$fautifs"
}
deployer_app() {
  kubectl -n kit-production delete job $APP-migration --ignore-not-found >/dev/null
  kubectl apply -k "$K/application/dev" > "$T/app.log" || { cat "$T/app.log"; return 1; }
  kubectl -n kit-production wait job/$APP-migration --for=condition=Complete --timeout=3m >/dev/null \
    || { kubectl -n kit-production logs job/$APP-migration --all-containers; return 1; }
  kubectl -n kit-production logs job/$APP-migration --all-containers > "$T/migration.log" 2>&1 || true
  kubectl -n kit-production rollout restart deploy/$APP >/dev/null
  kubectl -n kit-production rollout status deploy/$APP --timeout=3m >/dev/null \
    || { kubectl -n kit-production logs deploy/$APP --tail=20; return 1; }
  sante_stable
}
# L'ancien pod doit avoir disparu (Traefik le garde sinon en amont : 502), les sondes jetables aussi
# (leur départ fait resynchroniser les règles réseau par kube-router), puis cinq réponses saines
# d'affilée.
sante_stable() {
  for _ in $(seq 1 60); do
    [ -z "$(kubectl -n kit-production get pods -l kit.foyer/sonde=oui --no-headers 2>/dev/null)" ] && break; sleep 1
  done
  local voulu; voulu=$(kubectl -n kit-production get deploy $APP -o jsonpath='{.spec.replicas}')
  for _ in $(seq 1 90); do
    [ "$(kubectl -n kit-production get pods -l app.kubernetes.io/name=$APP --no-headers 2>/dev/null | wc -l)" -eq "$voulu" ] && break; sleep 1
  done
  local suite=0
  for _ in $(seq 1 90); do
    if curl -sf -o /dev/null "$BASE/api/health"; then suite=$((suite + 1)); [ $suite -ge 5 ] && return 0; else suite=0; fi; sleep 1
  done
  echo "  (Traefik ne sert pas $BASE de façon stable)"; return 1
}
deployer_app || fatal "déploiement de l'application"
verifier "la migration a posé les deux schémas" "$(ls "$ROOT"/database/migrations/pending/*.up.sql | wc -l) $(ls "$ROOT"/database/cles/*.up.sql | wc -l)" \
  "$(echo 'SELECT count(*) FROM schema_migrations' | sql kit-production kit-mysql-0 todo) $(echo 'SELECT count(*) FROM schema_migrations' | sql kit-confiance kit-mysql-cles-0 todo_cles)"
verifier "santé en HTTPS par Traefik" ok "$(curl -s "$BASE/api/health" | jq -r .status)"

# Seconde barrière (ADR-004) sur la base du cluster : le login de l'application n'a aucun droit sur
# la base entière ni global, la vue est DEFINER en CASCADED CHECK OPTION, et une requête qui ne
# pose pas son propriétaire ne voit rien, même s'il y a des lignes.
seconde_barriere() {
  verifier "login $DB_APP : aucun droit global ni sur la base entière ($1)" 0 \
    "$(echo "SHOW GRANTS FOR '$DB_APP'@'%'" | sql kit-production kit-mysql-0 | grep -vE '^GRANT USAGE ON \*\.\* ' | grep -cE ' ON (\*\.\*|`todo`\.\*) ' || true)"
  verifier "vue todos : DEFINER, CASCADED CHECK OPTION ($1)" "DEFINER CASCADED" \
    "$(echo "SELECT SECURITY_TYPE, CHECK_OPTION FROM information_schema.VIEWS WHERE TABLE_SCHEMA = 'todo' AND TABLE_NAME = 'todos'" | sql kit-production kit-mysql-0 | tr '\t' ' ')"
  verifier "le login de l'application ne lit pas la table privée ($1)" vide \
    "$(r=$(sql_app 'SELECT count(*) FROM todos_lignes'); echo "${r:-vide}")"
  local total; total=$(echo 'SELECT count(*) FROM todos_lignes' | sql kit-production kit-mysql-0 todo)
  verifier "sans propriétaire posé, le login de l'application ne voit aucune des $total tâches ($1)" "oui 0" \
    "$([ "${total:-0}" -gt 0 ] && echo oui || echo non) $(sql_app 'SELECT count(*) FROM todos')"
}

echo "[3. smoke complet, inscription fermée, second facteur, rien en clair]"
EMAIL_A="a@exemple.test"; MDP_A="$(alea)"; EMAIL_B="b@exemple.test"; MDP_B="$(alea)"; EMAIL_C="c@exemple.test"; MDP_C="$(alea)"
accounts() { kubectl -n kit-production exec -i deploy/$APP -c server -- php bin/account.php "$@"; }
printf '%s\n' "$MDP_A" | accounts create "$EMAIL_A" >/dev/null && printf '%s\n' "$MDP_B" | accounts create "$EMAIL_B" >/dev/null \
  && printf '%s\n' "$MDP_C" | accounts create "$EMAIL_C" >/dev/null || fatal "création des comptes du smoke"
ETAT="$T/2fa"; mkdir -p "$ETAT"; chmod 700 "$ETAT"
if E2E_BASE_URL="$BASE" E2E_A_EMAIL="$EMAIL_A" E2E_A_PASSWORD="$MDP_A" E2E_B_EMAIL="$EMAIL_B" E2E_B_PASSWORD="$MDP_B" \
  E2E_C_EMAIL="$EMAIL_C" E2E_C_PASSWORD="$MDP_C" E2E_ETAT_2FA="$ETAT" \
  bash "$ROOT/harness/e2e-apiplatform.sh" > "$T/smoke.log" 2>&1; then ok "e2e-apiplatform contre le cluster"; else grep -n "✗" "$T/smoke.log"; tail -25 "$T/smoke.log"; ko "e2e-apiplatform contre le cluster"; fi

JSON=(-H 'Content-Type: application/json' -H "Origin: $BASE")
# Identifiants à côté de l'état du second facteur que le smoke a enrôlé (harness/connexion.py).
identifiants() { (umask 077; printf '{"email":"%s","password":"%s"}' "$2" "$3" > "$ETAT/$1.json"); }
session() {  # $1 : a|b → 200 si la session complète (mot de passe, puis code) est ouverte, sinon 401
  if python3 -I "$ROOT/harness/connexion.py" session "$BASE" "$ETAT/$1.json" > "$T/$1.cookie" 2>/dev/null; then printf 200; else printf 401; fi
}
auth() { curl -s -H "@$T/$1.cookie" "${@:2}"; }
titres() { auth "$1" "$BASE/api/todos" | jq -r '[.[].title | select(startswith("secret-"))] | sort | join(",")'; }
creer() { auth "$1" -o /dev/null -w '%{http_code}' -X POST "$BASE/api/todos" "${JSON[@]}" -d "{\"title\":\"$2\"}"; }
identifiants a "$EMAIL_A" "$MDP_A"; identifiants b "$EMAIL_B" "$MDP_B"
verifier "sessions A et B (second facteur), cookie Secure en HTTPS" "200 200" "$(session a) $(session b)"
verifier "A et B écrivent" "201 201" "$(creer a secret-a1) $(creer b secret-b1)"
verifier "chacun relit les siens" "secret-a1 secret-b1" "$(titres a) $(titres b)"
verifier "base métier : ni libellé ni courriel en clair" "0 0" \
  "$(echo "SELECT count(*) FROM todos_lignes WHERE title LIKE '%secret%'" | sql kit-production kit-mysql-0 todo) $(echo "SELECT count(*) FROM accounts WHERE email LIKE '%@%' OR email_index LIKE '%@%'" | sql kit-production kit-mysql-0 todo)"
seconde_barriere "au déploiement"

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
IP_DB=$(kubectl -n kit-production get svc kit-mysql -o jsonpath='{.spec.clusterIP}')
IP_CLES=$(kubectl -n kit-confiance get svc kit-mysql-cles -o jsonpath='{.spec.clusterIP}')
IP_BAO=$(kubectl -n kit-confiance get svc openbao -o jsonpath='{.spec.clusterIP}')
# curl : 28 (paquets jetés) ou 7 (rejet du contrôleur de NetworkPolicy de k3s) = bloqué ; tout autre
# code (une base MySQL ne parle pas HTTP) = la connexion a abouti. La sonde attend d'abord que les
# règles de sa nouvelle IP soient posées (kube-router les synchronise en quelques secondes).
SONDES="sleep 20; curl -s -o /dev/null -m 4 http://$IP_DB:3306/; printf 'base=%s ' \$?; curl -s -o /dev/null -m 4 http://$IP_CLES:3306/; printf 'coffre=%s ' \$?; curl -s -o /dev/null -m 4 http://$IP_BAO:8200/v1/sys/health; printf 'bao=%s ' \$?"
bloque() { sed -E 's/=(7|28)( |$)/=bloqué\2/g'; }
verifier "un pod quelconque ne joint ni les bases ni OpenBao" "base=bloqué coffre=bloqué bao=bloqué" "$(sonde sonde-intrus non "$SONDES" | xargs | bloque)"
sortie=$(sonde sonde-donnees oui "$SONDES; curl -s -o /dev/null -m 4 https://1.1.1.1/; printf 'internet=%s' \$?" | xargs | bloque)
case "$sortie" in
  *"=bloqué"*internet*|*"base= "*|"") ko "un pod d'accès aux données joint bases et OpenBao (obtenu « $sortie »)" ;;
  *) ok "un pod d'accès aux données joint bases et OpenBao ($sortie)" ;;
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
verifier "DELETE /api/me depuis la session de A" 200 \
  "$(auth a -o /dev/null -w '%{http_code}' -X DELETE "$BASE/api/me" "${JSON[@]}" -d '{"confirmation":"effacer mon compte"}')"
verifier "destruction de la clé journalisée (A, et C effacé par le smoke)" 2 \
  "$(echo "SELECT count(*) FROM destructions WHERE motif = 'effacement'" | sql kit-confiance kit-mysql-cles-0 todo_cles)"
# Un 502 vient de Traefik qui ne joint pas le pod (resynchronisation réseau de kube-router), pas de
# l'application : on le rejoue, et on le note dans le diagnostic.
session_passerelle() {
  local c i
  for i in 1 2 3 4 5; do
    c="$(session "$1")"
    if [ "$c" = 200 ] || [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/health")" != 502 ]; then break; fi
    echo "502 de la passerelle sur la session $1 (essai $i)" >> "$DIAG/passerelle.txt"; sleep 2
  done
  echo "$c"
}
verifier "A ne se reconnecte plus, B continue" "401 200" "$(session_passerelle a) $(session_passerelle b)"

journal_app() {  # sortie du serveur et journal de l'application (dans le pod, sans shell)
  kubectl -n kit-production logs deploy/$APP --tail=-1 2>/dev/null
  kubectl -n kit-production exec deploy/$APP -c server -- php -r '@readfile(getenv("KIT_VAR_DIR") . "/log/kit.log");' 2>/dev/null
}
journal_app > "$DIAG/application-etapes-2-5.log" 2>&1 || true
journaux_avant=$(journal_app)
controler_redemarrages "avant la perte totale"
echo "[6. perte totale : tout se reconstruit depuis les sauvegardes et une seule clé age]"
dump() { kubectl -n "$1" exec "$2" -c mysql -- sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysqldump -uroot --single-transaction --routines --triggers --no-tablespaces '"$3" 2>/dev/null; }
dump kit-production kit-mysql-0 todo > "$T/metier.sql"
dump kit-confiance kit-mysql-cles-0 todo_cles > "$T/cles.sql"
grep -q 'CREATE TABLE `todos_lignes`' "$T/metier.sql" && grep -q 'CREATE TABLE `destructions`' "$T/cles.sql" \
  && ok "sauvegardes des deux bases" || ko "sauvegardes des deux bases"
kubectl -n kit-production scale deploy/$APP --replicas=0 >/dev/null
arreter_pf
helm uninstall openbao -n kit-confiance --wait > /dev/null
kubectl -n kit-confiance delete pvc data-openbao-0 --wait=true >/dev/null
kubectl -n kit-production delete statefulset kit-mysql --wait=true >/dev/null
kubectl -n kit-confiance delete statefulset kit-mysql-cles --wait=true >/dev/null
kubectl -n kit-production delete pvc donnees-kit-mysql-0 --wait=true >/dev/null
kubectl -n kit-confiance delete pvc donnees-kit-mysql-cles-0 --wait=true >/dev/null
for _ in $(seq 1 60); do
  [ -z "$(kubectl get pods -n kit-production -l kit.foyer/base=oui -o name; kubectl get pods -n kit-confiance -o name)" ] && break; sleep 2
done
verifier "plus rien : ni OpenBao, ni bases, ni volumes" "" \
  "$(kubectl get pvc -n kit-production -o name; kubectl get pvc -n kit-confiance -o name; kubectl get pods -n kit-confiance -o name)"
monter_donnees || fatal "remontée des zones"
SOPS_AGE_KEY_FILE="$ID_SECOURS" "$ROOT/harness/secrets/coffre-serveur.sh" reconstruire > "$T/reprise.log" 2>&1 \
  || { cat "$T/reprise.log"; fatal "reconstruction d'OpenBao"; }
verifier "OpenBao reconstruit par une seule clé age de secours" 2 \
  "$(grep -cE "$OPENBAO_CLE v1 importée|$OPENBAO_CLE-index importée \(hmac\)" "$T/reprise.log" || true)"
sql kit-production kit-mysql-0 todo < "$T/metier.sql" || ko "restauration de la base métier"
sql kit-confiance kit-mysql-cles-0 todo_cles < "$T/cles.sql" || ko "restauration du coffre de clés"
poser_secrets
kubectl -n kit-production scale deploy/$APP --replicas=1 >/dev/null
# La migration rejouée ne trouve rien à appliquer, mais réaccorde au login de l'application ses
# droits (ils vivent dans la base `mysql`, que la sauvegarde de `todo` ne contient pas).
deployer_app || fatal "redéploiement après reconstruction"
verifier "B se reconnecte et relit son todo" "200 secret-b1" "$(session b) $(titres b)"
verifier "A, effacé, reste effacé" 401 "$(session a)"
verifier "B écrit à nouveau" 201 "$(creer b secret-b2)"
seconde_barriere "après reconstruction"

controler_redemarrages "après reconstruction"
journaux="$journaux_avant
$(journal_app; cat "$T"/*.log)"
if ! grep -q 'api/' <<<"$journaux"; then ko "journaux de l'application vides : le contrôle des secrets ne prouverait rien"; fi
for s in "$MDP_A" "$MDP_B" "$MDP_C" "secret-a1" "$(valeur db.env DB_PASSWORD)" "$(valeur instance.env KIT_SECRET)"; do
  if grep -qF -- "$s" <<<"$journaux"; then ko "un secret ou une donnée apparaît dans les journaux"; break; fi
done

if [ "$echecs" -eq 0 ]; then echo "[k8s] 🟢"; else echo "[k8s] 🔴 $echecs échec(s)"; exit 1; fi
