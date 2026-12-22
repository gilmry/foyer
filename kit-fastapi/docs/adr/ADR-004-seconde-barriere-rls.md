# ADR-004 — Seconde barrière du cloisonnement : politique de ligne PostgreSQL forcée

- **Statut** : proposé le 2026-12-20, à accepter par le superviseur
- **Date** : 2026-12-20
- **Issues** : foyer#46 (contrat commun des trois kits : cloisonnement par personne)
- **Couches touchées** : Adapter (persistance ×2), migrations, outil `app.accounts`, harnais (`verify`, `integration`, `mutants`), déploiement

## Contexte

L'ADR-001 §6 met le cloisonnement **dans le port** : chaque requête des dépôts porte
`owner_id = %s`. C'est une barrière unique. Une requête écrite à la main qui oublie le filtre (une
liste, un compte, une mise à jour en masse, un outil d'exploitation), et les données de tous les
comptes sortent ou changent, sans qu'aucun test au-dessus du port ne le voie forcément. Le contrat
commun des kits demande une seconde barrière, indépendante du code applicatif. Le mécanisme est
repris d'un projet consommateur où il est en service, rapporté au domaine du kit.

## Décision

### 1. Politique de ligne forcée, une par table à propriétaire

La migration `0004_row_level_security` met la table `todos` sous **politique de ligne**
(Row-Level Security) :

- `ENABLE` **et** `FORCE ROW LEVEL SECURITY` : le login applicatif est propriétaire de la table
  (il la crée par migration) ; sans `FORCE`, le propriétaire passe outre la politique ;
- une politique **unique** et exacte, en lecture comme en écriture :
  `USING (owner_id = todo_proprietaire()) WITH CHECK (owner_id = todo_proprietaire())`. Deux
  politiques permissives s'additionneraient : une seule est admise ;
- un déclencheur `BEFORE TRUNCATE` qui refuse (`insufficient_privilege`) : `TRUNCATE` ne passe pas
  par la politique de ligne.

Toute nouvelle table qui porte `owner_id` suit le même modèle, dans la migration qui la crée. Une
table à propriétaire laissée hors politique se décide par ADR et s'inscrit dans `EXCEPTIONS` de
`harness/politique_de_ligne.py` (liste fermée, vide dans le kit).

### 2. Le propriétaire est celui de la transaction, posé par le port

`todo_proprietaire()` lit `NULLIF(current_setting('todo.owner_id', true), '')` : sans variable, ou
vide, elle rend `NULL`, et **aucune ligne** n'est visible ni écrivable. Ni `SECURITY DEFINER`, ni
propriétaire autre que le login applicatif.

Les deux dépôts des todos (CQRS et ORM) posent la variable au début de **chaque** transaction,
avec le propriétaire que le port reçoit déjà : `SELECT set_config('todo.owner_id', %s, true)`.
Le troisième argument (`true`) la borne à la transaction : elle disparaît au `COMMIT` et ne fuit
pas d'une requête à l'autre sur une connexion réutilisée (pool, ORM). Le port ne change pas : la
seconde barrière reprend la valeur que la première filtre déjà, et rattrape le filtre oublié.

### 3. Un login sans `BYPASSRLS`, vérifié

Le login de l'application n'est ni superutilisateur ni `BYPASSRLS` (déjà exigé par l'ADR-001 et
vérifié par les gates `integration` et `deploiement`) : sinon la politique ne s'applique pas.

### 4. Les outils d'exploitation passent par la même barrière, ou la lèvent dans leur transaction

`app.accounts adopt` rattache des todos **sans propriétaire** : la politique les rend invisibles
à tous. La commande lève `FORCE` **dans sa propre transaction** (`ALTER TABLE … NO FORCE ROW LEVEL
SECURITY`, la mise à jour, puis `FORCE` à nouveau, avant le `COMMIT`) : PostgreSQL rend le
changement de schéma transactionnel, une erreur annule tout, et aucune autre transaction ne voit
la table sans `FORCE` (verrou exclusif le temps de la commande). C'est la seule exception, nommée
ici ; la suppression d'un compte emporte ses todos par la clé étrangère, que la politique ne
filtre pas (contrôles d'intégrité référentielle).

### 5. Deux preuves : le schéma migré, et les migrations lues sans base

- Gate `integration` : un **comparateur** lit le catalogue du schéma migré (`pg_class` :
  `relrowsecurity`, `relforcerowsecurity` ; `pg_policies` : politique unique, expressions ;
  `pg_trigger` : déclencheur `BEFORE TRUNCATE` ; `pg_roles` : `rolbypassrls`) et éprouve la
  barrière par des requêtes **sans filtre** : sans propriétaire posé, rien n'est rendu ni inséré ;
  sous A, une lecture, une mise à jour et une suppression sans `WHERE` ne touchent que les lignes
  de A ; une écriture au nom de B est refusée ; `TRUNCATE` est refusé ; `adopt` rend la table
  sous `FORCE`. Il fait foi.
- Gate `verify`, règle **R1** : `harness/politique_de_ligne.py` lit les migrations **sans base**,
  par motifs (limite nommée dans le fichier). Elle rend jouables par le gate `mutants` les mutants
  qui retirent `FORCE`, ouvrent la politique ou retirent le déclencheur.

Exigence : SEC-K39 (`docs/modele-de-menaces.md`).

## Conséquences

- Une requête des dépôts qui oublierait `owner_id = %s` ne rend plus que les lignes de l'appelant :
  la fuite devient un défaut fonctionnel visible, plus une fuite.
- Un dépôt qui ne pose pas la variable ne voit **rien** (échec fermé) : le gate `integration` et
  le smoke le montrent tout de suite.
- Un accès à la base hors de l'application (console, outil d'analyse) sous le login applicatif
  ne voit plus aucun todo sans poser la variable : c'est voulu. Une analyse globale passe par un
  rôle de lecture dédié, décidé par ADR du projet (hors kit).
- Coût : une requête `set_config` de plus par transaction des dépôts des todos.

## Hors périmètre

- Les tables d'identité (`accounts`, `auth_tokens`, `login_attempts`, `second_factors`,
  `recovery_codes`) ne sont pas sous politique : elles sont lues **avant** que l'identité soit
  établie (connexion, résolution d'un jeton), par empreinte ou par courriel. Leur cloisonnement
  reste celui du port.
- Un projet multi-entités (plusieurs propriétaires par ligne, partage) écrit sa propre politique ;
  le comparateur et la lecture statique se règlent par leurs constantes.

## Transposition aux autres kits

- **kit-actix** (PostgreSQL) : même migration, même fonction, `set_config(…, true)` posé par l'unité
  de travail au début de la transaction ; mêmes contrôles d'intégration.
- **kit-php** (MariaDB, sans politique de ligne) : l'équivalent le plus proche est une **vue
  filtrante** par propriétaire (`CREATE SQL SECURITY DEFINER VIEW todos_du_proprietaire AS SELECT …
  WHERE owner_id = @todo_owner_id WITH CHECK OPTION`, la variable de session posée par l'unité de
  travail), le login applicatif n'ayant **aucun droit** sur la table, seulement sur la vue
  (`GRANT` par vue) ; et des déclencheurs `BEFORE INSERT/UPDATE` qui refusent une ligne dont le
  propriétaire n'est pas la variable. La variable de session n'est pas bornée à la transaction :
  l'unité de travail la remet à `NULL` en sortie. À décider par ADR du kit-php : la barrière y
  suppose deux comptes de base (migrations, application), ce que l'hébergement infogéré doit
  permettre.

## Alternatives écartées

- **Politique sans `FORCE`, avec un login distinct du propriétaire** : plus propre en principe,
  mais un hébergement infogéré donne souvent un seul utilisateur par base ; `FORCE` donne la même
  garantie avec un seul login.
- **Variable posée pour la session** (`set_config(…, false)`) : fuit d'une requête à l'autre sur
  une connexion réutilisée.
- **Filtrer par une vue** sous PostgreSQL : contournable par une requête sur la table ; la politique
  s'applique à toute requête.
