# ADR-002 — Protection des données par personne : effacement cryptographique, compromission, restauration

- **Statut** : **accepté par le superviseur le 2026-11-29**
- **Déjà tranché par le superviseur** (2026-11-28) — le cadre seulement :
  - le chiffrement par personne vit **dans le domaine** du kit, et le kit sert deux standards :
    les applications rétrofitées aux **anciens standards Foyer** (données en clair) et les
    **nouveaux standards** (une clé par personne) ;
  - si le backend ou la base de production sont volés, **on n'a pas les données** : c'est OpenBao
    qui détient les clés, et on **révoque** les clés en cas de compromission ;
  - en mémoire, un **cache court** des clés, pas une copie permanente (ni SQLite chiffré, ni Redis) ;
  - la **clé maîtresse est persistée dans le dépôt**, chiffrée par SOPS pour **deux clés age** :
    si le cluster OpenBao tombe, on restaure tout ;
  - **détenteurs** : deux personnes, **deux identités age de secours chacune** (quatre
    destinataires), chacune sur une clé USB chiffrée par Cryptomator, coffre Cryptomator
    sauvegardé dans S3 ;
  - stockage des sauvegardes : local, S3 et Velero (à venir, hors de cet ADR) ;
  - **tests et développement sur des clés age temporaires** ; les quatre clés de production sont
    posées plus tard, au premier déploiement protégé.
- **Décisions de l'auteur de cet ADR, à valider** : points 2 à 10 ci-dessous.
- **Date** : 2026-11-28
- **Périmètre** : `kit-actix` (domaine, application, adaptateurs `coffre` et `chiffrement`, harnais)
- **S'articule avec** : Sluis ADR-017 (coffre de clés), ADR-018 (chiffrement par personne),
  ADR-044 (paliers ; point 4.5 le port `Chiffreur`, point 6 le risque assumé au palier 0) ;
  ADR-003 (palier régulé, qui reprend les points ouverts ci-dessous).

## Contexte

Le kit avait le port `Chiffreur` (spike foyer#28) mais aucun usage métier : les todos restaient en
clair. Une application qui ouvre des comptes doit pouvoir honorer un **droit à l'effacement** qui
tienne aussi dans les sauvegardes, et survivre au vol de sa base ou de son backend. Elle doit aussi
pouvoir **ne pas** le faire (palier 0 d'ADR-044) et y passer plus tard sans arrêt de service.

## Décision

**1. Deux niveaux, choisis par `TODO_PROTECTION`.**

| Niveau | Standard | Stockage | Effacement |
|---|---|---|---|
| `clair` (défaut) | anciens standards | en clair | suppression des lignes ; les sauvegardes gardent les données (risque d'ADR-044, point 6) |
| `par-personne` | nouveaux standards | `pp1:<clé>:<base64>`, AES-256-GCM lié à la ligne et au champ | **destruction de la clé** : toutes les copies deviennent illisibles, sauvegardes comprises |

**2. Trois étages de clés.**

- **Clé maîtresse** : dans le transit d'OpenBao, jamais exportable. Sa **copie de restauration**
  est dans le dépôt (`secrets/cle-maitresse.sops.yaml`), chiffrée par SOPS pour au moins deux
  destinataires age (`secrets/destinataires-age.txt`, clés publiques seulement).
- **Clé de personne** : une active par personne, engendrée par `transit/datakey`, conservée
  **enveloppée** par la clé maîtresse dans une **base séparée** (`CLES_DATABASE_URL`, tables
  `cles_personnes` et `destructions`).
- **Champ** : chiffré localement par la clé de personne.

Une base de données volée ne contient que des chiffrés ; le coffre de clés volé, que des clés
enveloppées ; les deux ensemble, toujours rien sans OpenBao.

**3. Cache court, pas de miroir.** La variante `openbao-cache` garde une clé désenveloppée au plus
`CHIFFREMENT_CACHE_TTL_S` secondes (défaut 30, **plafond 300**), au plus 10 000 clés, effacées de
la mémoire à leur libération. Le cache est **vidé** dès qu'OpenBao répond 401, 403 ou 503 (accès
révoqué, coffre scellé), et une clé est **oubliée avant sa destruction**. Conséquence : une
révocation prend effet en moins de `TTL` sur chaque instance ; une capture mémoire du backend ne
livre que les personnes actives dans la fenêtre. `CHIFFREMENT=local` (clé maîtresse dans le
processus) est **refusé** avec `par-personne` hors `TODO_ENV=development`.

**4. Rétrofit sans arrêt.** Une valeur sans l'en-tête `pp1:` est lue comme une valeur claire
héritée ; elle se protège à sa prochaine écriture, ou en masse par `accounts protect-existing`
(rejouable). À l'inverse, une valeur `pp1:` lue avec `clair` est **indisponible** (503), jamais
prise pour effacée.

**5. Effacement.** `DELETE /api/auth/me` (depuis une session, phrase de confirmation) ou
`accounts erase <courriel>` : **d'abord** les clés de la personne (journalisées, motif
`effacement`, sans donnée personnelle), **puis** le compte et ce qui en dépend. Une interruption
entre les deux laisse des données déjà illisibles ; l'effacement se rejoue.

**6. Plan de compromission**, du moins au plus grave :

1. **Couper l'accès de l'application** à OpenBao : `coffre-serveur.sh couper-acces` détruit ses
   secrets AppRole et révoque ses jetons ; tout répond 503 en moins de `TTL`, aucune donnée n'est
   servie. `nouvel-acces` rétablit l'accès (nouveau secret) une fois la cause traitée.
2. **Clé maîtresse exposée** : `cle-maitresse.sh tourner` (la nouvelle version naît **dans le
   dépôt**), committer, `coffre-serveur.sh importer`, puis `accounts rewrap` : chaque clé de
   personne est réenveloppée **par OpenBao** (`transit/rewrap`, elle n'existe jamais en clair hors
   du coffre), par lots, de façon rejouable, sans ressusciter une clé détruite entre-temps ; le
   bilan donne la plus ancienne version encore en usage. Enfin `coffre-serveur.sh relever-version
   N` : les versions antérieures ne déchiffrent plus, une enveloppe volée avant ne s'ouvre plus,
   même avec l'accès de l'application. Relever au-delà de la dernière version ou redescendre est
   refusé. **Limite** : si la clé maîtresse exposée l'a été **avec** une copie du coffre de clés,
   l'attaquant a pu ouvrir les clés de personne hors ligne ; réenvelopper ne suffit pas, il faut
   aussi l'étape 3 pour tout le monde (`renew-keys --all`). Un OpenBao restauré (point 7) repart
   sans minimum : rejouer `relever-version` après la restauration.
3. **Clés de personne exposées** (mémoire du backend) : `accounts renew-keys --all` — nouvelle clé,
   données réécrites dessous, **puis** anciennes clés détruites (motif `compromission`).

**7. Restauration après perte d'OpenBao.** Un OpenBao vide, puis `cle-maitresse.sh importer` avec
l'identité de **l'un ou l'autre** détenteur : toutes les versions sont importées dans l'ordre
(BYOK, `allow_rotation=false`), les numéros de version (`vault:vN:`) sont ceux du dépôt, et toute
clé de personne enveloppée avant la panne se rouvre. Restaurer le coffre de clés depuis une
sauvegarde impose ensuite `accounts replay-journal` : les clés détruites depuis la sauvegarde le
sont de nouveau. Gate : `harness/e2e-restauration-cle.sh`.

**8. OpenBao en mode serveur.** `coffre-serveur.sh amorcer` part d'un stockage vide :
initialisation à **une seule part** (la clé de descellement est déjà gardée par les détenteurs,
dans `secrets/descellement.sops.yaml`, mêmes destinataires que la clé maîtresse ; plusieurs parts
réunies dans un même fichier n'ajouteraient rien), descellement, import de la clé maîtresse,
politique `kit-app` limitée à `datakey`, `decrypt` et `rewrap` sur cette clé (et `hmac` sur la
clé d'index, point 11), AppRole de l'application
(jeton d'une heure, renouvelé par reconnexion), puis **révocation du jeton racine**. Toute
opération d'administration ultérieure régénère un jeton racine éphémère depuis la clé de
descellement (bris de glace) et le révoque aussitôt : aucun jeton durable n'existe. L'accès de
l'application (`OPENBAO_ROLE_ID`, `OPENBAO_SECRET_ID`) est écrit dans `.secrets/openbao-app.env`,
mode 600, jamais versionné ; un jeton fixe (`OPENBAO_JETON`) reste réservé au mode dev et est
refusé s'il est posé avec l'AppRole.

**9. Gates.** `tests/protection.rs` (effacement contre une sauvegarde prise avant, compromission
contre un dump, rétrofit, coffre injoignable, chiffré déplacé) ; `e2e-restauration-cle` (perte
d'OpenBao, restauration par le second détenteur, rotation, identité protégée par phrase de passe,
refus) ; `e2e-coffre-serveur` (amorçage, moindre privilège, reconnexion AppRole, exercice de
compromission, redémarrage scellé, aucun secret dans les journaux) ; `e2e-effacement` (les nouveaux
standards de bout en bout, deux bases et OpenBao serveur : rien en clair en base, rotation et
réenveloppement, version retirée, droit à l'effacement journalisé sans donnée personnelle,
sauvegarde métier restaurée illisible, sauvegarde du coffre corrigée par `replay-journal`, perte
totale reconstruite avec la seule clé de secours d'un détenteur, point 12).

**10. Clés temporaires.** `harness/secrets/cles-temporaires.sh` crée quatre identités jetables
(deux par détenteur) et un fichier de destinataires marqué « temporaire » dans
`.secrets/age-temporaire/` (mode 700, jamais versionné), et indique les variables qui y dirigent
aussi les fichiers SOPS. Les outils **refusent** des destinataires temporaires dès qu'un fichier
visé est sous `secrets/` : une clé maîtresse ou de descellement chiffrée pour des clés jetables ne
peut pas être committée. Passer en production, c'est poser les quatre clés publiques réelles dans
`secrets/destinataires-age.txt`, puis `cle-maitresse.sh creer` et `coffre-serveur.sh amorcer`.

**11. Index aveugle du courriel.** Le courriel est chiffré sous la clé de sa personne (contexte
`compte:<id>:email`) comme tout autre champ, et retrouvé par un **index aveugle** :
HMAC-SHA256 de `courriel‖0x00‖<courriel normalisé>` sous une clé d'index `<clé>-index` du
transit (`transit/hmac/…`), qui ne quitte jamais OpenBao. La clé d'index est **une seconde
entrée du même fichier SOPS** (`index`, chiffrée pour les mêmes détenteurs), importée en BYOK
**sans rotation** : la tourner obligerait à recalculer tous les index, et sa fuite seule ne révèle
rien (il faut aussi la base pour tenter un dictionnaire). Aux anciens standards, l'index est le
courriel lui-même : rien ne change.
- Rétrofit : `cle-maitresse.sh ajouter-index` (refuse si l'index existe), `coffre-serveur.sh
  importer`, puis `accounts protect-existing` réécrit courriels et index par lots.
- `accounts renew-keys` rechiffre aussi le courriel **avant** de détruire l'ancienne clé : un
  compte n'est jamais perdu par une rotation.
- Compte dont la clé est détruite : **introuvable** (connexion 401, session restaurée 401).
- Le sujet du verrou de connexion (`login_attempts`) reste une empreinte SHA-256 simple, purgée
  après un jour : il ne sert qu'à freiner, jamais à retrouver.
- Une inscription en doublon laisse une clé de personne orpheline : elle ne chiffre rien et ne
  nomme personne.
- La migration 0004 ne redescend pas tant qu'un courriel est chiffré (`ck_accounts_index_clair`) :
  c'est voulu, on ne déchiffre pas en masse par une migration. Revenir aux anciens standards passe
  par l'application, pas par le schéma.

**12. Reconstruction totale.** Si tout est perdu (cluster OpenBao, base métier, coffre de clés),
il suffit de **trois choses** et d'**une seule clé age** de secours :

| Élément | Où il vit | Contenu |
|---|---|---|
| le dépôt | Git (et ses miroirs) | `secrets/cle-maitresse.sops.yaml` (clé maîtresse, toutes versions, clé d'index), `secrets/destinataires-age.txt` |
| la sauvegarde métier | stockage de sauvegarde | `pg_dump` de la base de l'application (champs chiffrés seulement) |
| la sauvegarde du coffre de clés | autre stockage, autre seau | `pg_dump` de la base des clés (`cles_personnes`, `destructions`) |
| une clé age | chez un détenteur (clé USB Cryptomator, copie S3) | **jamais** dans une sauvegarde |

Procédure :
1. un OpenBao **neuf** (stockage vide) ;
2. `SOPS_AGE_KEY_FILE=<clé de secours> coffre-serveur.sh reconstruire` : refuse un OpenBao déjà
   initialisé ; archive la clé de descellement du cluster perdu (`.perdu-<date>`, jamais écrasée) ;
   amorce, importe la clé maîtresse **toutes versions** et la clé d'index, recrée l'AppRole, révoque
   le jeton racine ; commiter le nouveau `secrets/descellement.sops.yaml` ;
3. `coffre-serveur.sh relever-version N` (N du dernier `accounts rewrap`) ;
4. restaurer les deux sauvegardes (`pg_restore`) ;
5. `accounts replay-journal` si le journal des destructions est plus récent que la sauvegarde du
   coffre ;
6. reporter `.secrets/openbao-app.env` dans l'environnement du serveur et redémarrer.

Les index restaurés coïncident (même clé d'index), donc chacun se reconnecte par son courriel ;
une personne effacée reste effacée. Gate : `e2e-effacement`, étape 6, avec une clé de secours du
**second** détenteur jamais utilisée auparavant.

## Écart assumé avec Sluis ADR-017

ADR-017 veut une clé maîtresse qui ne sort jamais du coffre. Ici elle en a une **copie** dans le
dépôt. C'est le prix de la restauration voulue au point 7 : sans copie, perdre le cluster OpenBao
c'est perdre toutes les données, ce que ce cadre refuse avant le palier 4 (OpenBao répliqué).
La copie n'est ouvrable que par l'une des quatre identités age de secours (deux par détenteur),
tenues **hors de tout serveur** : chacune sur une clé USB chiffrée par Cryptomator, le coffre
Cryptomator sauvegardé dans S3 ; elles ne servent qu'à la restauration et à la rotation.
Qui détient le dépôt **et** une identité age détient la clé maîtresse : c'est écrit ici pour que le
choix des deux détenteurs soit un acte, pas un défaut.

Règles qui en découlent :

- le seau S3 des coffres Cryptomator est **distinct** de celui des sauvegardes de données, avec
  des accès distincts : un seul accès volé ne doit pas livrer à la fois les dumps et une identité ;
- chaque identité age est en plus **protégée par phrase de passe** (`age -p`) : la clé USB perdue
  et son mot de passe Cryptomator ne suffisent pas ;
- les mots de passe Cryptomator et age ne sont dans **aucun** dépôt, registre ou gestionnaire
  partagé avec l'autre détenteur ;
- un exercice de restauration par détenteur et par an (le gate le prouve avec des identités
  jetables ; l'exercice réel prouve que les clés USB s'ouvrent encore).

## Alternatives écartées

- **Copie permanente des clés en mémoire (SQLite chiffré en mémoire, Redis).** Une capture mémoire
  livrerait toutes les clés ; le chiffrement du SQLite aurait sa clé dans le même processus ; une
  révocation ne mordrait plus ; Redis sortirait les clés du processus et peut les écrire sur disque.
- **Clé maîtresse seulement dans OpenBao.** Conforme à ADR-017, mais la perte du cluster devient
  une perte totale, sans recours.
- **Une clé transit par personne dans OpenBao.** Effacement natif, mais un appel réseau par champ :
  coût à mesurer (ADR-044, point 5) avant de l'envisager.
- **Clés de personne dans la base applicative.** Une seule sauvegarde emporterait chiffrés et clés
  enveloppées ensemble, et la restauration d'une base ressusciterait les clés effacées.

## Conséquences

- Une application rétrofitée passe d'un standard à l'autre par configuration et par
  `protect-existing`, sans arrêt.
- Un champ chiffré ne se recherche plus en SQL (le titre devient `TEXT`, migration 0003). Le
  courriel se retrouve par son index aveugle (point 11, migration 0004).
- Une sauvegarde n'est restaurable que si le dépôt l'est aussi : le fichier SOPS fait partie du
  plan de sauvegarde (point 12).
- Le journal des destructions est à purger après rétention (`accounts purge-journal`).

## Points ouverts

- TLS entre l'application et OpenBao (zone coffre de Sluis) ; descellement automatique (auto-unseal)
  à étudier au palier où OpenBao est répliqué.
