# ADR-008 — Seconde barrière du cloisonnement : politique de ligne PostgreSQL forcée

- **Statut** : proposé le 2026-12-20, à accepter par le superviseur
- **Date** : 2026-12-20
- **Origine** : transposition de l'ADR-004 de kit-fastapi (même mécanisme, mêmes contrôles), au titre
  du nivellement des trois kits (foyer#46, contrat commun : cloisonnement par personne)
- **Couches touchées** : adaptateurs de persistance (sqlx CQRS et sea-orm), migration 0005, commande
  `accounts adopt`, harnais (`verify` R1, `integration`, `mutants`, `effacement`, `k8s`, `deploiement`)

## Contexte

Le cloisonnement est dans le port (SEC-K10) : chaque requête des dépôts porte `owner_id = $1`.
C'est une barrière unique ; une requête qui oublie le filtre (une liste, une mise à jour en masse,
un outil d'exploitation) expose ou modifie les todos de tous. kit-fastapi a posé une seconde
barrière en base, indépendante du code applicatif ; ce kit la reprend.

## Décision

1. **Politique de ligne forcée** (migration `0005_row_level_security`, identique à la 0004 de
   kit-fastapi) : `ENABLE` et `FORCE ROW LEVEL SECURITY` sur `todos` (le login applicatif est
   propriétaire de la table ; sans `FORCE`, il passerait outre), politique **unique**
   `USING (owner_id = todo_proprietaire()) WITH CHECK (owner_id = todo_proprietaire())`, et un
   déclencheur `BEFORE TRUNCATE` qui refuse. Toute nouvelle table à `owner_id` suit ce modèle ; une
   exception se décide par ADR et s'inscrit dans `EXCEPTIONS` de `harness/politique_de_ligne.py`.
2. **Le propriétaire est celui de la transaction, posé par l'unité de travail.** Les deux
   adaptateurs ouvrent pour chaque opération du port une transaction qui commence par
   `SELECT set_config('todo.owner_id', $1, true)` (`unite_de_travail` dans `src/adapter/mod.rs` et
   `src/adapter/orm.rs`) ; `true` borne la variable à la transaction, elle ne fuit pas vers la requête
   suivante du pool. `todo_proprietaire()` rend `NULL` sans variable : aucune ligne (échec fermé).
3. **`save` sans `ON CONFLICT DO UPDATE`** : `UPDATE … WHERE owner_id AND id`, puis, si rien n'a
   changé, `INSERT … ON CONFLICT (id) DO NOTHING`. Sous la politique, la ligne d'autrui en conflit
   lèverait une erreur au lieu d'être laissée.
4. **`owners()`** (rétrofit `accounts protect-existing`) ne peut plus lire `DISTINCT owner_id` : la
   table ne rend rien sans propriétaire déclaré. Il part des comptes et regarde, compte par compte
   et dans son unité de travail, s'il a des todos. Même résultat qu'avant, N requêtes au lieu d'une
   (commande d'opérateur, rare).
5. **`accounts adopt`** rattache des todos sans propriétaire, invisibles à tous : il lève `FORCE`
   **dans sa transaction** et le rend avant le `COMMIT` (verrou exclusif le temps de la commande).
   C'est la seule exception. L'effacement d'un compte emporte ses todos par la clé étrangère
   `ON DELETE CASCADE`, que la politique ne filtre pas (prouvé par `integration`).
6. **Login sans `BYPASSRLS`** : déjà exigé (SEC-K22), vérifié par `integration` et `deploiement`.
7. **Sauvegardes et lectures de contrôle** : sous la politique, le login applicatif ne lit aucun
   todo sans propriétaire déclaré, `pg_dump` compris. La sauvegarde de la base métier se fait par
   un rôle de sauvegarde au-dessus de la politique : superutilisateur `postgres` de CNPG (gate
   `k8s`, déjà le cas), superutilisateur de l'image dans le gate `effacement`, outil de sauvegarde
   de l'hébergeur infogéré. La restauration, elle, passe par le login applicatif : `pg_restore`
   charge les données avant de poser la politique (section post-données). Les lectures de contrôle
   des harnais passent par `kit_sql_controle` (`harness/ensure-images.sh`).
8. **Deux preuves.** Gate `integration` : un comparateur lit le catalogue du schéma migré
   (`pg_class`, `pg_policies`, `pg_trigger`, `pg_proc`, `pg_roles`), éprouve la barrière par des
   requêtes **sans filtre** (rien sans propriétaire ; sous A, lecture, mise à jour et suppression ne
   touchent que les lignes de A ; écrire au nom de B, donner ses todos, `TRUNCATE` : refusés),
   rejoue `down` puis `up`, l'adoption et l'effacement en cascade, sur sqlx **et** sea-orm. Gate
   `verify`, règle **R1** : `harness/politique_de_ligne.py`, repris à l'identique de kit-fastapi,
   lit les migrations sans base ; ses tests (`tests/harness/test_politique_de_ligne.py`, unittest)
   tuent les quatre mutants déclarés de la migration (le gate `mutants` joue désormais aussi des
   sélections `.py`).

Exigence : SEC-K23 (`docs/modele-de-menaces.md`) ; la K39 dans kit-fastapi.

## Conséquences

- Une requête qui oublierait le filtre ne rend plus que les lignes de l'appelant.
- Un adaptateur qui ne pose pas la variable ne voit rien : le défaut se voit tout de suite.
- Une console sous le login applicatif ne voit plus aucun todo sans poser la variable : voulu.
- Coût : une transaction et un `set_config` de plus par opération du port.
- Dans les gates à PostgreSQL de développement, le login est sans privilège (`kit_actix_app`) :
  la politique s'y applique, comme en production.

## Hors périmètre

Les tables d'identité (`accounts`, `auth_tokens`, `login_attempts`, `oidc_requests`, et celles du
second facteur) sont lues avant que l'identité soit établie : leur cloisonnement reste celui du port.
