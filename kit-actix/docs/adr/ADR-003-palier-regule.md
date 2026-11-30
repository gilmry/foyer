# ADR-003 — Palier « régulé » : FAPI 2.0, traçabilité compatible HDS et SecNumCloud

- **Statut** : **accepté par le superviseur le 2026-11-29**
- **Déjà tranché par le superviseur** (2026-11-28) : la cible est **FAPI 2.0**, avec une
  **traçabilité compatible HDS et SecNumCloud**.
- **Décisions de l'auteur de cet ADR, à valider** : points 1 à 5 ci-dessous.
- **Amendement proposé le 2026-11-29, à valider** : alignement sur l'identité sans PKI de la
  plateforme (Sluis, ADR-042) : aucune autorité de certification opérée, donc **pas de mTLS**.
  Les jetons sont liés par **DPoP** pour tous les clients, navigateur comme machine ; un client
  s'authentifie par `private_key_jwt` (clé née sur la machine, publique déclarée dans Keycloak).
  Le point ouvert « DPoP ou mTLS » est tranché par cet alignement.
- **Date** : 2026-11-28
- **Périmètre** : `kit-actix` (identité, http, application, adaptateurs), harnais, compose Sluis
- **S'articule avec** : ADR-002 (protection par personne) ; Sluis ADR-044 (paliers), où ce palier
  reste à référencer.

## Contexte

SecNumCloud et HDS qualifient un **opérateur**, pas un logiciel. FAPI 2.0 est un profil que
l'application et son serveur d'identité peuvent atteindre eux-mêmes. Le kit vise donc FAPI. Pour
SecNumCloud et HDS, il fournit les **preuves applicatives** que l'audit de l'opérateur demandera.

## Décision

### 1. Hébergement

En production régulée, le cluster tourne chez un prestataire **qualifié SecNumCloud** (et
**certifié HDS** pour des données de santé), dans le périmètre de sa qualification. Un k3s
auto-opéré hors de ce périmètre n'est pas éligible à ce palier.

### 2. Profil FAPI 2.0 Security Profile

- **Jetons liés à l'expéditeur** : DPoP, pour tous les clients (amendement du 2026-11-29). Un jeton porteur volé
  n'est plus rejouable.
- **Délégation Keycloak** :
  - PAR obligatoire ;
  - PKCE S256 ;
  - authentification du client par `private_key_jwt`, sans secret partagé ;
  - flux implicite et ROPC interdits ;
  - `iss` vérifié dans la réponse d'autorisation (RFC 9207) ;
  - politiques de client Keycloak qui imposent tout cela.
- **Jetons** :
  - accès courts (≤ 5 min) ;
  - audience restreinte ;
  - clés de signature tournées, publiées par JWKS ;
  - refus de `alg=none` et des algorithmes faibles.
- **Identité interne (sessions)** : elle reste réservée aux paliers inférieurs. Au palier régulé,
  `TODO_IDENTITE=oidc` est exigé, avec une authentification forte côté Keycloak (passkeys, 2FA).
- **Gate** : le banc de conformité de l'OpenID Foundation (FAPI 2.0) contre le compose Sluis, plus
  `e2e-fapi` (jeton rejoué sans preuve DPoP → 401 ; requête sans PAR → refus).

### 3. Traçabilité des accès

- **Journal d'accès** (qui, quoi, quand, d'où, quel résultat) pour toute lecture et toute écriture
  d'une donnée protégée. On journalise l'identifiant de la personne concernée et l'acteur, jamais
  la donnée.
- **Intégrité** : le journal est **chaîné** (chaque entrée porte l'empreinte de la précédente) et
  envoyé à un puits **en ajout seul** (object-lock S3, ou SIEM de l'hébergeur). L'application ne
  peut ni le modifier ni l'effacer.
- **Corrélation** avec les journaux d'audit d'OpenBao (`decrypt`, `datakey`) et de Keycloak.
- **Horodatage** synchronisé (NTP de l'hébergeur), avec une durée de conservation à fixer selon la
  finalité.
- **Droit d'accès de la personne** : `accounts access-log <courriel>` rend la liste des accès à
  ses données.
- **Effacement** (ADR-002) : le journal ne garde qu'un identifiant technique. Après l'effacement,
  les entrées sont pseudonymisées et ne nomment plus la personne.
- **Alertes** : rafale de `decrypt`, accès hors des heures, échecs d'authentification en série.
- **Gate** : `e2e-tracabilite` (chaque accès est journalisé ; une entrée altérée casse la chaîne ;
  l'application ne peut pas effacer ; aucune donnée en clair dans le journal).

### 4. Fermetures préalables reprises d'ADR-002

- TLS mutuel application ↔ OpenBao ;
- index aveugle (HMAC) du courriel ;
- secrets k3s chiffrés au repos ;
- NetworkPolicies en refus par défaut ;
- Pod Security « restricted » ;
- images signées et vérifiées à l'admission ;
- sauvegardes sur des seaux séparés avec object-lock.

### 5. Preuves pour l'audit

Le pipeline produit un **dossier de preuves** à chaque release : résultats des gates, SBOM,
rapport du banc FAPI, exercice de restauration, exercice de coupure d'accès. Il ne remplace pas :

- le pentest par un prestataire PASSI ;
- l'analyse de risques EBIOS RM ;
- l'audit de l'opérateur.

## Alternatives écartées

- **Se déclarer SecNumCloud ou HDS sur un k3s auto-opéré** : c'est impossible, ce sont des
  qualifications d'opérateur.
- **Garder des jetons porteurs opaques** : ils ne sont pas conformes à FAPI, car un jeton volé se
  rejoue.
- **Journaliser dans la base de l'application** : un administrateur ou un attaquant de la base peut
  réécrire l'historique.

## Points ouverts

- Choix du prestataire qualifié, et vérification de sa qualification réelle et de son périmètre.
- ~~DPoP ou mTLS selon les clients~~ : DPoP partout, tranché par l'alignement sur Sluis ADR-042 (amendement du 2026-11-29, à valider).
- Durée de conservation du journal d'accès (à arbitrer avec le DPO).
- Coût et calendrier du PASSI et d'EBIOS RM.
