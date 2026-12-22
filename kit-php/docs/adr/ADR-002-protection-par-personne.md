# ADR-002 — Protection des données par personne : effacement cryptographique, compromission, restauration

- **Statut** : **proposé** (2026-12-20), à accepter par le superviseur
- **Reprend** : l'ADR-002 de `kit-actix` (acceptée le 2026-11-29), son cadre et ses points 1 à 12.
  Le contrat est le même : mêmes standards (`clair` et `par-personne`), mêmes trois étages de clés,
  même ordre d'effacement, mêmes outils de la clé maîtresse (`harness/secrets/`, copiés à
  l'identique sauf le nom de clé par défaut, `kit-php`), **mêmes gates sous les mêmes noms**
  (foyer#59). Ce document ne redit pas le pourquoi : il dit comment le kit PHP le tient, et
  motive chaque écart.
- **Date** : 2026-12-20
- **Périmètre** : `kit-php` (domaine `src/Domain/Protection/`, application
  `src/Application/Protection/`, adaptateurs `src/Adapter/Protection/`, coffre `database/cles/`,
  harnais)

## Décision

1. **Deux standards, un port.** `TODO_PROTECTION=clair` (défaut, anciens standards) ou
   `par-personne`. Le port `TodoRepository` est **toujours** décoré par
   `ProtectedTodoRepository` (racine de composition `Services`) : les deux adaptateurs HTTP et les
   deux persistances (CQRS, Doctrine) restent inchangés et prouvés. Une valeur protégée s'écrit
   `pp1:<identifiant de clé>:<base64>` ; le chiffré est un AEAD dont les données associées sont
   l'emplacement (`todo:<id>:title`). Seul le libellé est protégé aujourd'hui.
2. **Trois étages de clés**, comme kit-actix : clé maîtresse dans le transit d'OpenBao (copie
   SOPS+age dans `secrets/cle-maitresse.sops.yaml` du projet) ; une clé de données par personne,
   conservée **enveloppée** seulement, dans une **base séparée** (`CLES_DB_*`, tables
   `cles_personnes` et `destructions`, schéma `database/cles/`, login sans privilège propre) ; les
   champs chiffrés sous la clé de leur personne. Port domaine : `Chiffreur` et `CoffreDeCles`.
3. **Variantes** : `CHIFFREMENT=local` (clé maîtresse dérivée du secret de l'instance,
   développement seulement, **refusée dès que `KIT_PUBLIC_URL` est posée**) et `openbao`
   (`datakey`, `decrypt`, `rewrap` du transit ; accès par AppRole, `OPENBAO_ROLE_ID` +
   `OPENBAO_SECRET_ID`, ou par le jeton du mode dev, `OPENBAO_JETON` ; les deux sont exclusifs).
   Service de clés injoignable, accès coupé, coffre scellé : **503**, jamais une valeur servie
   en clair ou chiffrée, jamais une écriture en clair.
4. **Rétrofit** : une valeur sans en-tête `pp1:` est lue comme claire, et protégée à sa prochaine
   écriture. Une instance repassée en `clair` qui lit une valeur protégée répond 503.
5. **Effacement** (`php bin/account.php erase <courriel>`, cas d'usage `EffacerPersonne`) :
   **d'abord** les clés (journal `destructions` : identifiant de clé, date, fin de rétention, motif,
   **sans donnée personnelle**), **puis** les tâches, le compte et ses jetons. Une sauvegarde de la
   base métier restaurée ne se relit plus ; une sauvegarde du coffre restaurée se corrige par
   `php bin/account.php replay-journal`. Une tâche dont la clé n'existe plus est absente des listes
   et introuvable (404).
6. **Compromission et rotation** : `coffre-serveur.sh couper-acces` / `nouvel-acces` ;
   `cle-maitresse.sh tourner`, `coffre-serveur.sh importer`, `php bin/account.php rewrap` (par
   lots, rejouable, ne ressuscite pas une clé détruite entre-temps ; il donne la version minimale
   en usage), puis `coffre-serveur.sh relever-version N`.
7. **Restauration et reconstruction totale** : identiques à kit-actix (points 7 et 12) ; le dépôt,
   les deux sauvegardes (base métier, coffre) et une clé age suffisent.
8. **Gates** (mêmes noms et mêmes commandes que kit-actix, dans `harness/ci.sh`) :
   `e2e-chiffrement.sh`, `e2e-restauration-cle.sh`, `e2e-coffre-serveur.sh`, `e2e-effacement.sh`.
   Exigences SEC-K40 à SEC-K45 (`docs/modele-de-menaces.md`), citées par les tests et gardées par
   des mutants déclarés (`tests/mutants/catalogue.toml`). Clés age **temporaires** pour les gates
   (point 10 de kit-actix, outil `cles-temporaires.sh`).

## Écarts avec kit-actix, motivés

- **Pas de variante `openbao-cache`** (point 3 de kit-actix). PHP ne garde rien d'une requête à
  l'autre ; un cache partagé demanderait APCu ou un fichier, c'est-à-dire une copie des clés en
  clair hors de la requête, ce que le cadre écarte (« un cache court, pas une copie permanente »).
  Les clés ouvertes vivent le temps d'une requête (`Protecteur`) : une clé désenveloppée une fois
  par requête et par personne (prouvé par `e2e-chiffrement`, journal d'audit d'OpenBao). Effet de
  bord favorable : une coupure d'accès prend effet **dès la requête suivante**, sans attendre un
  TTL. Coût : un appel `decrypt` par requête qui lit des données protégées, et une connexion
  AppRole par requête.
- **XChaCha20-Poly1305 (libsodium) au lieu d'AES-256-GCM.** `ext-sodium` est livrée avec PHP ;
  la propriété est la même (AEAD, données associées), avec un nonce de 24 octets tiré au hasard
  sans limite pratique de volume par clé. Les chiffrés ne sont pas échangés entre kits : chaque
  projet garde son kit.
- **Pas de module de mesure** (`/api/personnes`, `/api/mesure/compteurs` de kit-actix) : le gate
  `chiffrement` éprouve directement le domaine Todo, sur la route réelle, avec un jeton porteur.
- **Unicité de la clé active** par une colonne générée unique : MySQL n'a pas d'index partiel.
- **Conteneurs et ports propres au kit** (`todo-php-openbao`, port 18210 et suivants), pour qu'un
  gate de kit-actix joué en même temps ne partage ni ne détruise le même OpenBao.

## Ajouts du 2026-12-20 (vague 4 du nivellement)

- **Effacement par l'API** : `DELETE /api/me` (`eraseAccount`, corps `EffacementInput`, réponse
  `Erased`, mêmes schémas que kit-actix ; chemin `/api/me` du kit au lieu de `/api/auth/me`).
  Depuis la session du navigateur seulement (`sessionCookie`), sous contrôle d'origine, phrase
  « effacer mon compte » recopiée ; un jeton porteur reçoit 403 (un jeton volé n'efface pas un
  compte). Même cas d'usage que `account.php erase` (`EffacerPersonne`), puis déconnexion. La règle
  C1 du gate `verify` rougit si l'opération accepte autre chose que la session. **L'adaptateur
  vanilla ne la sert pas** : il n'a que le jeton porteur (ADR-001), et l'effacement est par
  contrat refusé au jeton ; la servir n'y donnerait que des 403. Elle figure parmi les opérations
  « à servir » de vanilla, comme la connexion. Exigence SEC-K46.
- **Renouvellement des clés de personne** (point 6.3 de kit-actix) : `account.php renew-keys
  <courriel>|--all` — l'ancienne clé cesse d'être active (reste lisible), une nouvelle est tirée,
  les tâches sont réécrites dessous, **puis** les anciennes clés sont détruites (motif
  `compromission`, journalisées). Une interruption avant la destruction ne perd rien ; on rejoue.
  Exigence SEC-K47, deux mutants déclarés.
- **`account.php protect-existing`** (point 4) : protège par lots les libellés clairs hérités,
  personne par personne ; rejouable (une valeur déjà protégée n'est pas réécrite).

## Courriel chiffré et index aveugle (point 11, fait le 2026-12-22, SEC-K49)

Le report de la première vague tenait au temps, pas au sens ; il est levé, aligné sur kit-fastapi
(2a74277) et kit-actix :

- `accounts.email` porte, aux nouveaux standards, le chiffré `pp1:` sous la clé de la personne
  (contexte `compte:<id>:email`) ; `accounts.email_index` (unique) l'index aveugle
  `vault:v1:<base64>`, HMAC-SHA-256 de `courriel ‖ 0x00 ‖ <courriel>` par
  `transit/hmac/<OPENBAO_CLE>-index/sha2-256` (clé `hmac` importée sans rotation par
  `harness/secrets`, droit `update` seul dans la politique AppRole) ; en `local`, sous une clé
  dérivée de la maîtresse. Aux anciens standards, l'index est le courriel lui-même (migration 0008,
  qui remplit l'index des comptes existants et refuse de redescendre tant qu'un courriel est
  protégé).
- La recherche (connexion, outils) passe par l'index ; une panne du service de clés refuse
  (503, ou outil en erreur), jamais un repli sur le clair. Un compte dont la clé est détruite est
  **introuvable**, même restauré d'une sauvegarde : son courriel ne s'ouvre plus.
- `protect-existing` protège aussi les courriels hérités ; `renew-keys` réécrit le courriel sous la
  nouvelle clé **avant** de détruire l'ancienne.
- Port `Chiffreur::indexer`, `Protecteur::indexer`, `PdoAccountRepository` (les comptes n'ont
  qu'une implémentation, ADR-001) avec le `Protecteur` de l'instance.

## Preuves de bout en bout (2026-12-22)

`renew-keys` et `protect-existing` sont joués par le gate `effacement` contre OpenBao en mode
serveur (sections 7 et 8) : compte et tâche hérités en clair protégés, rejouable ; nouvelle clé,
tâches et courriel réécrits dessous, ancienne clé détruite et journalisée (`compromission`), la
personne se retrouve par son courriel et relit tout. Le gate `chiffrement` vérifie le courriel
chiffré dans les trois variantes et le refus sans service de clés.

## Conséquences

- La protection est un choix de configuration, pas une branche du code : le port, les deux
  adaptateurs HTTP et les deux persistances sont les mêmes dans les deux standards.
- `todos.title` passe en `TEXT` (migration 0004) : un chiffré dépasse 255 caractères. La règle des
  255 caractères reste au domaine, sur le texte clair. La migration descendante refuse de tronquer
  un chiffré.
- Un projet aux nouveaux standards a besoin d'un OpenBao et d'une seconde base : sur un hébergement
  infogéré sans OpenBao, il reste aux anciens standards (`clair`).
