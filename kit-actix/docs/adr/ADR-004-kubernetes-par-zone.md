# ADR-004 — Kubernetes : Kustomize par zone pour l'application, Helm pour les briques tierces

- **Statut** : **accepté par le superviseur le 2026-11-29**
- **Date** : 2026-11-28
- **Périmètre** : `kit-actix/deploiement/k8s/`, gate `harness/e2e-k8s.sh`
- **S'articule avec** : ADR-002 (protection par personne, reconstruction totale) ; ADR-003 (palier
  régulé, fermetures préalables) ; Sluis ADR-017 (OpenBao), ADR-026 (CloudNativePG), ADR-029
  (K3s + Flux), ADR-035 (sauvegardes de la zone 2), ADR-038 (images par empreinte), ADR-043 et
  ADR-044 (zones et paliers).

## Contexte

Sluis doit offrir **le même contrat qu'alwaysdata** : passer de l'un à l'autre n'est qu'un
changement de cible (Sluis ADR-045, proposé). Le palier 0 reste alwaysdata ; Sluis vient ensuite,
sur un K3s de trois petites machines (OVH Public Cloud), avec un namespace par zone, des
conteneurs plafonnés à 1 Go, des quotas et des règles réseau.

Le kit se déploie aujourd'hui sur un hébergement infogéré (alwaysdata) et en compose. La
production visée, Sluis, est un k3s piloté par Flux, découpé en zones. Il faut pouvoir **simuler
cette architecture sur le poste**, avec les mêmes briques et les mêmes fermetures, et le prouver
par un gate, sans attendre le cluster réel. La mémoire est le plafond du poste (≈ 8 Go en WSL) :
le profil de dev doit tenir dans 2 à 3 Go.

## Décision

### 1. Deux outils, deux usages

- **Kustomize** pour ce que le kit écrit : l'application (`application/base`, surcouches `dev` et
  `production`) et les zones (`zones/production`, `zones/confiance`). Du YAML lisible, sans
  gabarits, que Flux applique tel quel (un Kustomization Flux par zone, comme Sluis ADR-043).
- **Helm** pour les briques tierces, versions **épinglées** dans `deploiement/k8s/versions.env` :
  opérateur CloudNativePG, OpenBao (raft). Kyverno s'ajoute au profil « comme en production ».
  Images par empreinte partout (Sluis ADR-038).

### 2. Une zone, un namespace, refus par défaut

| Zone | Namespace | Contenu |
|---|---|---|
| production | `kit-production` | application, migration (Job), base métier (CNPG) |
| confiance | `kit-confiance` | OpenBao (raft), coffre des clés enveloppées (CNPG) |

- Chaque namespace impose Pod Security **« restricted »** et commence par une NetworkPolicy qui
  **refuse tout**. Les seuls flux ouverts : Traefik → application ; pods d'accès aux données
  (`kit.foyer/acces-donnees: "oui"`) → base métier, coffre de clés, OpenBao ; opérateur CNPG →
  ses bases ; DNS et API Kubernetes pour qui en a besoin.
- Le coffre de clés vit dans la zone **confiance**, à côté d'OpenBao, pas avec la base métier :
  voler la base métier ne donne pas les clés enveloppées, et les clés enveloppées ne s'ouvrent
  pas sans OpenBao (ADR-002).
- Un namespace ne protège pas les ressources : chaque zone porte un **LimitRange** (conteneur
  plafonné à 1 Go, valeurs par défaut pour qui n'en déclare pas) et un **ResourceQuota** (mémoire,
  pods, volumes). Un conteneur qui dépasse est refusé à l'admission ; le gate le prouve.
- L'application n'a ni jeton de compte de service, ni shell (distroless, uid 65532), ni écriture
  sur son système de fichiers.

### 3. Les secrets ne passent pas par le dépôt

Le dépôt ne porte que des manifestes. Les secrets (accès AppRole, adresse du coffre de clés,
certificat) sont posés par l'opérateur, ou par le gate, avec `kubectl create secret`. En
production, ils viendront d'OpenBao par un opérateur de secrets (point ouvert). La clé maîtresse
et la clé de descellement restent dans le dépôt, chiffrées par SOPS (ADR-002).

### 4. Sauvegardes : CNPG pour les bases, Velero hors des bases

Sluis n'utilise pas Velero. Le kit ne l'impose donc pas pour les bases : **CNPG** les sauvegarde
(archivage WAL et sauvegardes de base vers S3, Sluis ADR-026), et le gate prouve déjà la
restauration par `pg_dump` / `pg_restore`. Velero est proposé **seulement** pour ce qui n'est pas
une base : volumes MinIO et instantanés raft d'OpenBao. Écart à arbitrer avec le dépôt Sluis.

### 5. age et GPG : un seul fichier, plusieurs destinataires

Les sauvegardes de la zone 2 de Sluis sont chiffrées par GPG (ADR-035), le kit chiffre ses
secrets par age. Pas de choix à faire : SOPS chiffre pour **plusieurs destinataires** à la fois.
Les fichiers SOPS du kit porteront les quatre clés age **et** la sous-clé GPG de la YubiKey
Sluis ; l'une ou l'autre suffit à restaurer. Le gate le prouvera (étape à ajouter).

### 6. Ce que prouve le gate `e2e-k8s`

Sur un cluster k3d **neuf**, détruit à la fin :

1. CNPG et OpenBao par Helm, zones par Kustomize ;
2. OpenBao amorcé depuis le dépôt (clés age temporaires), migration des deux bases par un Job ;
3. smoke complet en HTTPS (cookies `__Host-`), inscription fermée, comptes créés par la commande
   d'opérateur ; aucun titre ni courriel en clair dans la base métier ;
4. un pod quelconque ne joint ni la base ni OpenBao ; un pod d'accès aux données les joint mais
   ne sort pas sur Internet ; un pod privilégié est refusé à l'admission ;
5. droit à l'effacement : clé détruite, compte introuvable ;
6. perte totale : OpenBao et les deux bases détruits, volumes compris ; tout revient depuis le
   dépôt, les deux sauvegardes et **une** clé age de secours.

## Alternatives écartées

- **Tout en Helm, y compris l'application** : des gabarits pour un seul Deployment, illisibles en
  revue, alors que Flux applique Kustomize directement.
- **Tout en Kustomize, y compris les tierces** : recopier et maintenir les manifestes de CNPG et
  d'OpenBao, au lieu de suivre leurs versions publiées.
- **kind ou minikube** : k3d fait tourner le même k3s que Sluis (Traefik, local-path, contrôleur
  de NetworkPolicy intégré).
- **Un seul namespace** : il ne simule pas les zones, et une NetworkPolicy oubliée y ouvre tout.

## Conséquences

- Le profil dev tient dans environ 2,5 Go ; le profil « comme en production » (Kyverno, deux
  répliques, budget d'interruption) se lance sous le verrou commun des gates lourds.
- Le gate demande k3d, kubectl, kustomize et helm sur le poste.
- Toute montée de version d'une brique passe par `versions.env`, puis par le gate.

## Points ouverts

- Hot reload dans le cluster de dev (source montée et `cargo watch`) : pour l'instant, le hot
  reload reste dans le compose, le cluster sert à prouver.
- Flux : publier les manifestes en OCIRepository dans un registre local k3d et laisser Flux
  réconcilier, comme en production.
- Opérateur de secrets (External Secrets ou l'injecteur OpenBao) en production.
- Descellement automatique (KMS OVH en production Sluis) ; ici, descellement à la main.
- Destinataire GPG dans SOPS et preuve de restauration par la YubiKey (point 5).
- Velero pour les volumes hors bases (point 4), à valider côté Sluis.
- CNPG à une instance ici ; Sluis vise un primaire et deux réplicas, à prouver sur trois nœuds
  (profil « comme en production »).
- Portabilité d'un namespace d'un K3s à l'autre (Flux + SOPS, CNPG, Velero, bascule DNS par
  l'humain) : le gate en prouve la partie données, pas encore la bascule.
