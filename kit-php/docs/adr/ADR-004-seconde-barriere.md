# ADR-004 — Seconde barrière du cloisonnement sur MariaDB : vues filtrantes à contexte de connexion

- **Statut** : accepté le 2026-12-22 par le PO (proposé le 2026-12-20) ; mis en œuvre dans le kit le 2026-12-22 (voir « Mis en
  œuvre ») : deux comptes en local et dans le gate `integration` de la répétition, **un compte**
  sur le site déployé tant que l'API de l'hébergeur n'en crée qu'un. Reste « proposé » jusqu'à la
  vérification de `GRANT OPTION` chez l'hébergeur.
- **Date** : 2026-12-20
- **Issues** : foyer#46 (contrat commun des trois kits : cloisonnement par personne) ; transposition
  de l'ADR-004 de kit-fastapi (politique de ligne PostgreSQL forcée)
- **Couches touchées** (à la mise en œuvre) : migrations, Adapter (persistance CQRS et Doctrine),
  harnais (`ensure-images.sh`, `integration`, `verify`, `mutants`, `repeter-deploiement.sh`),
  `deploiement/alwaysdata/deployer.sh`

## Contexte

L'ADR-001 §1 met le cloisonnement **dans le port** : chaque requête des dépôts porte
`owner_id = ?`. C'est une barrière unique ; une requête écrite à la main qui oublie le filtre rend
ou modifie les données de tous les comptes. kit-fastapi y ajoute une politique de ligne PostgreSQL
forcée. MariaDB et MySQL n'ont pas de politique de ligne. La section « Transposition aux autres
kits » de l'ADR-004 de kit-fastapi propose pour kit-php une vue filtrante
`SQL SECURITY DEFINER … WITH CHECK OPTION` sur une **variable de session**, des déclencheurs
`BEFORE INSERT/UPDATE`, et deux comptes de base. Avant d'écrire la migration, le montage a été
essayé sur les moteurs (scripts jetables, `mariadb:lts` avec et sans journal binaire, `mysql:8.0`) :
deux de ses trois pièces ne passent pas.

## Mesuré (2026-12-20)

| Essai, joué par un compte de migrations sans `SUPER` | MariaDB LTS sans journal binaire | MariaDB LTS avec journal binaire | MySQL 8.0 (journal binaire par défaut) |
|---|---|---|---|
| Vue qui lit une variable de session (`WHERE owner_id = @todo_owner_id`) | refusée (1351) | refusée (1351) | refusée (1351) |
| Fonction stockée qui rend la variable, appelée par la vue | passe | **refusée (1419, `SUPER` exigé)** | **refusée (1419)** |
| Déclencheur `BEFORE INSERT` | passe | **refusé (1419)** | **refusé (1419)** |
| Table de contexte par connexion + vues `SQL SECURITY DEFINER … WITH CHECK OPTION` | passe | passe | passe |

Sur la dernière ligne, avec un compte applicatif qui n'a de droits que sur les deux vues : sans
contexte posé, la vue ne rend aucune ligne ; sous B, une mise à jour sans `WHERE` ne touche que la
ligne de B ; une insertion au nom de A est refusée (`CHECK OPTION failed`) ; poser le contexte
d'une autre connexion est refusé ; lire la table directement est refusé (1142).

Un hébergeur mutualisé active en général le journal binaire (réplication, sauvegarde à un instant)
et ne donne jamais `SUPER` ni `log_bin_trust_function_creators` : **fonction stockée et
déclencheurs sont donc écartés**, même si la répétition locale (MariaDB sans journal binaire) les
laisserait passer. Seuls des objets que tout compte propriétaire de sa base peut créer restent.

## Décision proposée

### 1. La table des todos devient privée ; l'application lit et écrit une vue

La migration `0006_seconde_barriere` renomme `todos` en `todos_lignes` et crée :

```sql
CREATE TABLE todo_contexte (
  connexion BIGINT UNSIGNED NOT NULL PRIMARY KEY,
  owner_id  CHAR(36) NOT NULL,
  pose_a    BIGINT NOT NULL
);
CREATE SQL SECURITY DEFINER VIEW mon_contexte AS
  SELECT connexion, owner_id, pose_a FROM todo_contexte WHERE connexion = CONNECTION_ID()
  WITH CHECK OPTION;
CREATE SQL SECURITY DEFINER VIEW todos AS
  SELECT <colonnes> FROM todos_lignes
  WHERE owner_id = (SELECT c.owner_id FROM todo_contexte c WHERE c.connexion = CONNECTION_ID())
  WITH CHECK OPTION;
```

La vue garde le nom `todos` : les requêtes des deux persistances (CQRS, Doctrine) et le mappage de
`TodoRecord` ne changent pas. `WITH CHECK OPTION` refuse toute insertion ou mise à jour d'une ligne
qui sortirait de la vue : il tient le rôle que la transposition donnait aux déclencheurs.

### 2. Le propriétaire est celui de la connexion, posé par le port

Les deux dépôts posent le contexte avec le propriétaire que le port reçoit déjà, au début de chaque
opération (`DELETE FROM mon_contexte`, puis `INSERT INTO mon_contexte (connexion, owner_id, pose_a)
VALUES (CONNECTION_ID(), ?, UNIX_TIMESTAMP())`) et le retirent en sortie (`DELETE FROM
mon_contexte`, dans un `finally`). Une connexion ne peut
poser que **son** contexte (la vue `mon_contexte` est sous `CHECK OPTION`). Le port ne change pas.

Risque nommé : les numéros de connexion recommencent à 1 au redémarrage du serveur ; un contexte
oublié (processus tué entre la pose et le retrait) pourrait alors être hérité par une connexion
neuve qui n'en pose pas. Parades : la vue des todos ne retient qu'un contexte posé depuis moins de
cinq minutes (`pose_a`), et `bin/migrate.php up` retire à chaque déploiement les contextes périmés
(il ne vide pas tout : une requête en cours sur l'ancienne version perdrait le sien). Le port
retire et repose le contexte avant chaque opération : seule une requête écrite hors du port
pourrait hériter, pendant au plus cinq minutes, d'un contexte orphelin.

### 3. Deux comptes de base

- **migrations** (`<compte>_<instance>`, celui d'aujourd'hui) : propriétaire du schéma, joue
  `bin/migrate.php`, est le `DEFINER` des vues ;
- **application** (`<compte>_<instance>_app`) : `SELECT, INSERT, UPDATE, DELETE` sur les vues
  `todos` et `mon_contexte`, et sur les tables sans propriétaire de ligne (comptes, jetons,
  compteurs, second facteur) ; **aucun droit sur `todos_lignes` ni sur `todo_contexte`**.

L'hébergement infogéré cible (alwaysdata) permet plusieurs utilisateurs de base par compte et
des droits par base ; des droits **par table** passent par un `GRANT` joué par le compte de
migrations, qui doit donc détenir `GRANT OPTION` sur sa base : **à vérifier chez l'hébergeur**
avant la mise en œuvre (non prouvé). `deployer.sh` créerait le second utilisateur par l'API de
l'hébergeur (geste existant de `hebergeur.sh`, inchangé) et écrirait ses identifiants dans la
configuration de l'instance ; `harness/repeter-deploiement.sh` le rejouerait contre le faux serveur
d'API, MariaDB **avec journal binaire** pour être au plus près de l'hébergeur.

### 4. Deux preuves

- Gate `integration` : un **comparateur** lit le catalogue du schéma migré
  (`information_schema.VIEWS` : `SECURITY_TYPE = DEFINER`, `CHECK_OPTION = CASCADED`, définition ;
  `information_schema.TABLE_PRIVILEGES` et `SHOW GRANTS` : le compte applicatif n'a aucun droit sur
  `todos_lignes` ni `todo_contexte`) et éprouve la barrière par des requêtes **sans filtre** sous
  les deux persistances : sans contexte, rien n'est rendu ni inséré ; sous A, lecture, mise à jour et
  suppression sans `WHERE` ne touchent que A ; une écriture au nom de B est refusée ; le contexte
  d'une autre connexion est refusé.
- Gate `verify`, règle **R1** : un lecteur des migrations sans base (au plus près de
  `politique_de_ligne.py` de kit-fastapi) vérifie que toute table à `owner_id` est privée derrière
  une vue `SQL SECURITY DEFINER … WITH CHECK OPTION` filtrée sur `CONNECTION_ID()`. Il rend
  jouables les mutants déclarés qui retirent `WITH CHECK OPTION`, passent la vue en
  `SQL SECURITY INVOKER` ou retirent le filtre.

Exigence prévue : SEC-K39, comme kit-fastapi.

## Mis en œuvre (2026-12-22)

- Migration `0006_seconde_barriere` (réversible) ; décorateur `Adapter/Todo/BarriereDeLigne`
  autour des deux dépôts, choisi par `RepositoryFactory` (CQRS sur la connexion PDO, Doctrine sur
  la connexion de l'`EntityManager`). Une insertion dont l'identifiant existe chez un autre
  propriétaire est invisible par la vue et refusée par la clé primaire (23000) : le décorateur la
  rend en `OwnershipViolationException`, comme avant.
- **Deux comptes, facultatifs** : `db_migrations` dans la configuration (`DB_MIGRATIONS_USER`,
  `DB_MIGRATIONS_PASSWORD`). Posés, `bin/migrate.php` et `harness/reset-db.php` se connectent par
  ce compte, puis `Adapter/Migration/Cloisonnement` accorde au login de `db` `SELECT, INSERT,
  UPDATE, DELETE` sur chaque vue et chaque table **sans** `owner_id` (ni `todos_lignes`, ni
  `todo_contexte`, ni `schema_migrations`). Absents : **mode un compte**, le login de `db` migre
  et sert ; la vue filtre toujours les requêtes de l'application (une requête sans filtre ne rend
  que le propriétaire posé), mais ce login peut lire `todos_lignes` : la seconde barrière protège
  alors de l'oubli d'un filtre, pas d'une requête écrite exprès contre la table privée.
- Harnais local (MySQL 8, journal binaire actif) : deux comptes, `kit_php_mig` (propriétaire de
  `todo`, `GRANT OPTION` sur elle seule) et `kit_php_app` (aucun droit de base). Le fichier
  `var/harness/kit-migrations.env` n'est transmis qu'aux outils qui migrent ou inspectent
  (`kit_php_mig`), jamais au serveur du kit.
- Répétition de déploiement : le gate `integration` y est rejoué sur MariaDB **avec journal
  binaire**, à deux comptes. Le site déployé reste à **un compte** : `hebergeur.py` (socle commun
  aux trois kits) ne crée qu'un utilisateur `<compte>_<instance>`, avec les droits de la base
  entière, et l'API ne donne pas de droits par table. Passer à deux comptes chez l'hébergeur
  demande de créer le second utilisateur (geste à ajouter au socle commun, hors de ce kit) et de
  vérifier que l'utilisateur propriétaire y détient `GRANT OPTION` : **non vérifié**.
- Preuves : gate `integration` (catalogue `information_schema.VIEWS` et `TRIGGERS`/`ROUTINES`,
  requêtes sans filtre, droits du login applicatif à deux comptes) ; gate `verify` règle **R1**
  (`harness/barriere_de_ligne.php`, lecture des migrations sans base) ; mutants déclarés
  `M-SEC-K39-1` à `-5` (vue INVOKER, sans CHECK OPTION, sans filtre ; contexte jamais posé ou jamais
  retiré). Exigence SEC-K39 au modèle de menaces.
- Les lecteurs du harnais qui comptent les lignes sans contexte (`dump-auth.php todos`,
  `e2e-effacement.sh`, `e2e-chiffrement.sh`, `repeter-deploiement.sh`) lisent `todos_lignes` par le
  compte des migrations ou par root.

## Conséquences

- Coût par opération : deux ordres de plus (poser et retirer le contexte), sur la même connexion.
- Un outil d'exploitation qui touche les todos de tous (effacement, rotation, `protect-existing`)
  passe par le port, donc par le contexte de chaque personne, ou par le compte de migrations.
- Une migration de données sur `todos_lignes` se joue avec le compte de migrations, hors de la vue.
- Projet dérivé : toute table à propriétaire suit le même modèle dans la migration qui la crée.

## Alternatives écartées

| Option | Pourquoi non |
|---|---|
| Vue sur variable de session (`@todo_owner_id`) | Refusée par les deux moteurs (1351). |
| Fonction stockée qui rend la variable | Exige `SUPER` dès que le journal binaire est actif (1419) : impossible sur un hébergement mutualisé. |
| Déclencheurs `BEFORE INSERT/UPDATE` | Même refus (1419) ; `WITH CHECK OPTION` couvre les écritures par la vue. |
| Un seul compte de base | Le compte qui possède la table la lit sans filtre : la vue ne barrerait rien. |
| Vues par propriétaire, ou `CURRENT_USER()` par personne | Un compte de base par personne : hors de portée d'un hébergement mutualisé. |
