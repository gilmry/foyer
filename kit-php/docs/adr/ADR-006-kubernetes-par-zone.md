# ADR-006 — Kubernetes : la même architecture par zone que kit-actix et kit-fastapi, image FrankenPHP

- **Statut** : proposé le 2026-12-22, à accepter par le superviseur
- **Date** : 2026-12-22
- **Périmètre** : `kit-php/deploiement/k8s/`, gate `harness/e2e-k8s.sh`
- **Reprend** : l'ADR-004 de kit-actix (accepté le 2026-11-29) et l'ADR-007 de kit-fastapi, qui en
  portent les raisons ; ici, seul ce qui diffère pour PHP et MySQL.
- **S'articule avec** : ADR-002 (protection par personne, reconstruction totale), ADR-004 (seconde
  barrière par vue DEFINER) ; Sluis ADR-017 (OpenBao), ADR-038 (images par empreinte), ADR-043 et
  ADR-044 (zones).

## Contexte

kit-actix et kit-fastapi se prouvent sur un k3s jetable monté comme Sluis (zones Kustomize, OpenBao
raft par Helm, réseau fermé, Pod Security « restricted », reconstruction totale depuis une clé age).
kit-php ne se prouvait que sur l'hébergement infogéré et en conteneurs nus : un projet dérivé qui
vise Sluis n'avait ni manifestes ni preuve.

## Décision

### 1. Les manifestes et le gate des deux autres kits

Mêmes zones (`kit-production`, `kit-confiance`), mêmes règles réseau en refus par défaut, mêmes
plafonds et quotas, mêmes versions épinglées (k3s, chart OpenBao, image de sonde), même amorçage
d'OpenBao par `harness/secrets/coffre-serveur.sh`, même parcours du gate. Le cluster du gate a son
nom (`kit-php-gate`) et ses ports (HTTPS 8445, OpenBao 18214) : les trois gates ne se gênent pas.

### 2. MySQL en StatefulSet, pas d'opérateur

La base du kit est MySQL (MariaDB chez l'hébergeur). CloudNativePG n'a pas d'équivalent MySQL au
même niveau dans Sluis : chaque zone a un StatefulSet `mysql:8.0` épinglé par empreinte (uid 999,
seccomp, capacités retirées, un volume). Le gate crée les comptes après le premier démarrage, mots
de passe par l'entrée standard du client : `kit_php_mig` détient la base (GRANT OPTION sur elle
seule), `kit_php_app` n'a que ce que `bin/migrate.php` lui accorde, le coffre a son login dans
l'autre zone. Sauvegarde et restauration par `mysqldump` ; la migration rejouée réaccorde les
droits du login applicatif (ils vivent dans la base `mysql`, hors de la sauvegarde).

### 3. Image d'exécution : FrankenPHP sur Alpine, sans shell, non-root

- Base `dunglas/frankenphp:1-php8.3-alpine` épinglée par empreinte : PHP 8.3 (celui des gates) et
  Caddy en un seul binaire, qui sert `public/` par le même contrôleur frontal que l'hébergeur.
- `apk upgrade` à la construction (la base du 2026-12-22 portait trois failles hautes de busybox
  déjà corrigées par Alpine), `pdo_mysql` ajouté, `php.ini` de production ; puis **le shell,
  busybox et apk sont retirés** en dernière couche. Utilisateur 65532.
- Le binaire `frankenphp` amont porte la capacité de fichier `cap_net_bind_service` : sous
  `allowPrivilegeEscalation: false` et toutes capacités retirées, le noyau refuse de l'exécuter
  (« operation not permitted »). La construction le recopie, ce qui retire la capacité ; le
  service écoute sur 8080 et n'en a pas besoin.
- `image/Caddyfile` est le pendant de `public/.htaccess` : fichiers cachés refusés (403) sauf
  `/.well-known/`, tout ce qui n'est pas un fichier de `public/` passe par le contrôleur frontal,
  et les fichiers statiques portent `nosniff`, `DENY` et `no-referrer` (posés seulement s'ils
  manquent). Le mode `php-server` en ligne de commande servait `/.htaccess` et les fichiers
  statiques sans ces en-têtes : le smoke l'a vu au premier passage.
- La version est construite comme par `deploiement/alwaysdata/deployer.sh` (arbre versionné sans
  configuration locale, `vendor/` sans dépendances de dev, cache du noyau préchauffé au chemin
  final `/app`) dans l'image PHP des gates.
- Système de fichiers en lecture seule, `/tmp` en `emptyDir` (journaux, sessions, données de
  Caddy), aucune capacité, pas de jeton de compte de service. Mémoire : 512 Mi.
- Trivy scanne l'image avant le cluster ; **aucune exception** (`trivyignore.yaml` vide). Une
  exception future est datée, dans le délai du plan, et arbitrée par le PO.
- `bin/migrate.php up --coffre` migre le coffre de clés (le Job migre les deux bases). Un premier
  conteneur d'initialisation attend que les deux bases répondent (60 s au plus) : kube-router
  n'ouvre les règles réseau d'un pod neuf qu'après l'avoir vu démarrer, et une migration qui se
  connecte aussitôt est refusée (constaté au premier passage du gate).

### 4. Ce que le gate prouve en plus, pour ce kit

- **Seconde barrière sur la base du cluster** : le login de l'application n'a aucun droit global
  ni sur la base entière, ne lit pas la table privée `todos_lignes`, la vue `todos` est `DEFINER`
  en `CASCADED CHECK OPTION`, et sans contexte posé elle ne rend aucune ligne alors que la table en
  a ; vérifié au déploiement et après la reconstruction totale.
- **Le gate e2e-apiplatform entier** joué contre le cluster (mode distant, comptes créés par
  `bin/account.php` dans le pod, second facteur, effacement par l'API d'un troisième compte), puis
  les sessions par `harness/connexion.py`, qui fait confiance à l'autorité de test par
  `CONNEXION_CA` et résout `kit.localhost` sur la boucle locale (comme les deux autres kits).

## Conséquences

- Gate `k8s` dans `harness/ci.sh`, sauté par `KIT_K8S=0` (alors écrit « non joué », jamais vert) ;
  obligatoire si le projet vise Sluis.
- **Une seule réplique**, écart avec les deux autres kits (deux répliques et un budget
  d'interruption en production) : les sessions d'API Platform sont des fichiers du pod. Deux
  répliques demandent d'abord des sessions en base. C'est ce qui reste.
- Deux serveurs à suivre : Apache et PHP-FPM ou fcgid chez l'hébergeur (gate `deploiement`),
  FrankenPHP dans le cluster (gate `k8s`). Le contrôleur frontal et les en-têtes sont les mêmes :
  l'application les pose.

## Alternatives écartées

- **`php:8.3-fpm-alpine` et un nginx à côté** : deux conteneurs, un shell dans chacun, les mêmes
  failles de busybox à la date du choix ; rien de plus prouvé.
- **Le serveur intégré de PHP** (celui du harnais) : pas fait pour la production.
- **Un opérateur MySQL** (MySQL Operator, Percona, MariaDB Operator) : une brique de plus à
  épingler et à suivre, hors du socle actuel de Sluis.
