# ADR-007 — Kubernetes : la même architecture par zone que kit-actix, image distroless Python

- **Statut** : proposé le 2026-12-22, à accepter par le superviseur
- **Date** : 2026-12-22
- **Périmètre** : `kit-fastapi/deploiement/k8s/`, gate `harness/e2e-k8s.sh`
- **Reprend** : l'ADR-004 de kit-actix (accepté le 2026-11-29), qui en porte les raisons ; ici, seul
  ce qui diffère pour Python.
- **S'articule avec** : ADR-004 (seconde barrière RLS), ADR-005 (protection par personne,
  reconstruction totale) ; Sluis ADR-017 (OpenBao), ADR-026 (CloudNativePG), ADR-038 (images par
  empreinte), ADR-043 et ADR-044 (zones).

## Contexte

kit-actix se prouve sur un k3s jetable monté comme Sluis (zones Kustomize, CloudNativePG et
OpenBao raft par Helm, réseau fermé, Pod Security « restricted », reconstruction totale depuis une
clé age). kit-fastapi ne se prouvait que sur l'hébergement infogéré et en conteneurs nus : un
projet dérivé qui vise Sluis n'avait ni manifestes ni preuve. Le nivellement des kits demande le
même gate, au même niveau d'exigence.

## Décision

### 1. Les manifestes et le gate de kit-actix, tels quels

Mêmes zones (`kit-production`, `kit-confiance`), mêmes règles réseau, plafonds et quotas, mêmes
versions épinglées (k3s, charts CNPG et OpenBao, image PostgreSQL), même amorçage d'OpenBao par
`harness/secrets/coffre-serveur.sh` (identique dans les trois kits), même parcours du gate. Le
cluster du gate a son nom (`kit-fastapi-gate`) et ses ports (8444, 18212) : les deux gates ne se
gênent pas.

### 2. Image d'exécution : distroless Python de Debian 13, non-root

- Base `gcr.io/distroless/python3-debian13:nonroot` (uid 65532, sans shell), épinglée par
  empreinte. Son Python est celui des **paquets Debian** (3.13) : Trivy le connaît et le suit,
  contrairement à un interpréteur recopié d'une autre image.
- Les dépendances sont installées **depuis le verrou** (versions et empreintes) par
  `deploiement/alwaysdata/construire.sh`, dans `python:3.13-slim-trixie` (le même Python), puis
  copiées avec `app/`, `database/` et `public/` : un seul chemin de construction, celui de
  l'hébergement infogéré. Les gates du poste restent sur Python 3.12 (l'hébergeur) ; le gate `k8s`
  prouve l'image 3.13 de bout en bout (chargement de l'application, migration, smoke complet).
- Système de fichiers en lecture seule, `/tmp` en `emptyDir`, aucune capacité, pas de jeton de
  compte de service. Mémoire : 512 Mi (Argon2id réserve 64 Mio par vérification).
- Trivy scanne l'image avant le cluster ; **aucune exception** (`trivyignore.yaml` vide). Une
  exception future est datée, dans le délai du plan, et arbitrée par le PO.

### 3. Ce que le gate prouve en plus, pour ce kit

- **Seconde barrière sous CNPG** : le login applicatif de CNPG (propriétaire de sa base) n'est ni
  superutilisateur ni `BYPASSRLS`, la politique de ligne de `todos` est **forcée**, et une requête
  sous ce login qui ne déclare pas son propriétaire ne voit aucune ligne ; vérifié au déploiement
  et après la reconstruction totale (`pg_restore`).
- **Second facteur exigé** dans le cluster : les sessions passent par `harness/connexion.py`
  (mot de passe, puis code), qui fait confiance à l'autorité de test par `CONNEXION_CA` et résout `kit.localhost` sur la boucle locale (comme kit-actix).
- Les clés d'instance (`TODO_SECRET_KEY`, `TODO_MFA_KEY`) sont un secret posé par l'opérateur
  (`kit-fastapi-cles-instance`), jamais un fichier du dépôt.

## Conséquences

- Gate `k8s` dans `harness/ci.sh`, sauté par `KIT_K8S=0` (alors écrit « non joué », jamais vert) ;
  obligatoire si le projet vise Sluis.
- Deux Pythons à suivre : 3.12 (hébergeur, gates du poste) et 3.13 (image distroless). Quand
  une base distroless portera le Python de l'hébergeur, les deux se rejoindront par une montée de
  `versions.env`.

## Alternatives écartées

- **Distroless de Debian 12 (Python 3.11)**, premier choix : sa base la plus récente (scannée le
  2026-12-22) portait des failles hautes déjà corrigées chez Debian (`python3.11-minimal`,
  `zlib1g`) ; le gate serait resté rouge, ou aurait demandé une exception. Debian 13 passe sans.
- **Recopier le Python 3.12 de `python:slim` dans une base distroless** : un interpréteur hors des
  paquets, que Trivy ne voit pas ; le scan serait vert sans rien dire.
- **`python:3.12-slim` comme image d'exécution** : un shell et un gestionnaire de paquets dans
  l'image livrée, contre la règle de kit-actix (distroless, non-root).
