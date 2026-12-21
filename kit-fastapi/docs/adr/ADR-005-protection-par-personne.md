# ADR-005 — Protection des données par personne : effacement cryptographique, compromission, restauration

- **Statut** : proposé le 2026-12-20, à accepter par le superviseur
- **Date** : 2026-12-20
- **Issues** : foyer#59 (protection par personne dans les trois kits) ; reprend la décision de
  `kit-actix/docs/adr/ADR-002-protection-par-personne.md`, mêmes noms, mêmes gates
- **Couches touchées** : Domaine (`app/domain/protection/`), Application
  (`app/application/protection/`), Adapter (chiffreurs, coffre de clés, fabrique), HTTP (route
  d'effacement, 503), migrations (`0005`, `database/cles/`), outils `app.migrate`, `app.accounts`,
  harnais (`chiffrement`, `effacement`)

## Contexte

Un compte supprimé laisse ses données dans chaque sauvegarde de la base. Une base ou un backend
volés livrent tout. Le kit ne savait ni effacer une personne jusque dans ses sauvegardes, ni limiter
ce qu'un vol emporte, ni réagir à une clé compromise autrement qu'en coupant le service. Les
autres kits portent la même exigence (foyer#59) : le contrat, les gates et les noms sont communs.

## Décision

**1. Deux niveaux, choisis par `TODO_PROTECTION`.** `clair` (le défaut, **anciens standards**) :
les champs restent en clair, l'effacement est la suppression des lignes, les sauvegardes gardent la
donnée (risque assumé, à dire au registre). `par-personne` (**nouveaux standards**) : chiffrement
par personne, effacement cryptographique, révocation. Le titre du todo est le champ personnel du
domaine de démonstration ; un projet protège ses propres champs par le même décorateur
(`TodosProteges` : un dépôt du port, au-dessus de l'adaptateur de persistance inchangé).

**2. Trois étages de clés.** La **clé maîtresse** vit dans le service de clés (OpenBao, moteur
`transit`) et n'en sort jamais. Chaque personne a sa **clé de données** (256 bits, tirée par
`datakey`), rangée seulement **enveloppée** dans le **coffre de clés**, une base PostgreSQL séparée
de la base métier (`CLES_DATABASE_URL`, schéma `database/cles/`, `python -m app.migrate --cles up`).
Un champ est chiffré AES-256-GCM sous la clé de sa personne, son contexte (`todo:<id>:title`) en
donnée associée, rangé `pp1:<identifiant de clé>:<base64>`. Recopié sur une autre ligne, il ne
s'ouvre pas ; la clé d'autrui est introuvable (chaque opération du coffre reçoit la personne).

**3. Port `Chiffreur`, quatre variantes (`CHIFFREMENT`).** `clair` ; `local` (clé maîtresse dans le
processus, `CHIFFREMENT_CLE_LOCALE`, **refusé hors développement**) ; `openbao` ; `openbao-cache`
(défaut sous `par-personne`) : une clé désenveloppée est gardée au plus `CHIFFREMENT_CACHE_TTL_S`
secondes (30 par défaut, plafond 300, 10 000 clés), **vidée** dès qu'OpenBao répond 401, 403 ou 503,
oubliée avant sa destruction. Service de clés ou coffre injoignable : **503**, jamais de clair, et
jamais une donnée chiffrée prise pour effacée. L'application se connecte par **AppRole**
(`OPENBAO_ROLE_ID`, `OPENBAO_SECRET_ID`), jeton renouvelé avant échéance ; `OPENBAO_JETON` (jeton
fixe) est réservé au mode dev d'OpenBao et refusé avec l'AppRole.

**4. Rétrofit sans arrêt.** Une valeur sans l'en-tête `pp1:` est une valeur claire héritée : lue
telle quelle, chiffrée à sa prochaine écriture, ou en masse par `python -m app.accounts
protect-existing` (rejouable). Le titre passe en `TEXT` (migration `0005`), sa longueur reste bornée
par le domaine.

**5. Effacement.** `DELETE /api/auth/me` (`eraseAccount` au contrat : session de navigateur
seulement, jamais un jeton porteur, phrase « effacer mon compte ») ou `python -m app.accounts erase
<courriel>` : les clés de la personne d'abord, puis le compte et ce qui en dépend (clés étrangères
en cascade). Le journal des destructions garde l'identifiant technique de la clé, la date, la fin de
rétention (365 jours) et le motif, **ni personne ni courriel** ; `purge-journal` retire les entrées
échues.

**6. Plan de compromission**, du moins au plus grave :
1. **couper l'accès de l'application** à OpenBao (révoquer son AppRole) : tout répond 503, le cache
   se vide au premier refus ;
2. **clé maîtresse exposée** : tourner la clé `transit`, `python -m app.accounts rewrap`
   (réenveloppe chaque clé de personne sous la version courante, par OpenBao, sans qu'elle existe en
   clair hors du service ; rejouable, une clé détruite n'est pas ressuscitée), puis relever
   `min_decryption_version` à la version que la commande annonce ;
3. **clé de personne exposée** : `python -m app.accounts renew-keys <courriel>` : nouvelle clé,
   données réécrites dessous, **puis** anciennes clés détruites (motif `compromission`).

**7. Restauration.** Une sauvegarde de la base métier restaurée ne rend rien de lisible d'une
personne effacée : sa clé n'existe plus. Une sauvegarde du coffre restaurée ramènerait sa clé :
`python -m app.accounts replay-journal` la détruit de nouveau. On restaure donc le coffre **sans**
son journal, ou l'on rejoue le journal le plus récent.

**8. Gates.** `tests/application/test_protection.py` et `tests/http/` (doubles, sans base) ;
`harness/e2e-chiffrement.sh` (les quatre variantes, rien en clair en base, 503 sans OpenBao, cache
pendant le TTL puis 503) ; `harness/e2e-effacement.sh` (deux bases, chiffré seul, rotation et
`rewrap`, enveloppe v1 refusée, effacement journalisé, sauvegarde métier illisible, sauvegarde du
coffre corrigée par le journal, reconstruction totale, §13) ; `harness/e2e-coffre-serveur.sh` (§11) ;
`harness/e2e-restauration-cle.sh` (§12). Exigences `SEC-K40` à `SEC-K44` du modèle de menaces.

**9. Index aveugle du courriel** (repris du point 11 de l'ADR-002 de `kit-actix`). Le courriel est
chiffré sous la clé de sa personne (contexte `compte:<id>:email`) comme tout autre champ, et
retrouvé par un **index aveugle** : HMAC-SHA-256 de `courriel ‖ 0x00 ‖ <courriel normalisé>` sous
une clé d'index `<OPENBAO_CLE>-index` du transit (`transit/hmac/…`, type hmac), qui ne quitte
jamais OpenBao (`OPENBAO_CLE_INDEX` pour un autre nom). Port : `Chiffreur.indexer` ; service :
`Protecteur.indexer` ; décorateur `ComptesProteges` au-dessus du port de stockage `AccountStore`
(CQRS et ORM). La clé d'index est **une seconde entrée du fichier SOPS** de la clé maîtresse
(`index`), importée en BYOK **sans rotation** : la tourner obligerait à recalculer tous les index,
et sa fuite seule ne révèle rien (il faut aussi la base pour tenter un dictionnaire). Aux anciens
standards, l'index est le courriel lui-même : rien ne change.
- Migration `0006` : `email` en `TEXT`, colonne `email_index` (unicité) ; elle ne redescend pas tant
  qu'un courriel est chiffré ou indexé (contrainte `ck_accounts_index_clair`) : on ne déchiffre pas
  en masse par une migration.
- Rétrofit : `protect-existing` réécrit courriels, index et titres ; `renew-keys` rechiffre le
  courriel **avant** de détruire l'ancienne clé (un compte n'est jamais perdu).
- Sans clé d'index : 503, jamais de repli sur le clair. Compte dont la clé est détruite :
  **introuvable** (connexion 401, session restaurée 401), même revenu d'une sauvegarde.
- Le sujet du verrou de connexion (`login_attempts`) reste une empreinte à clé d'instance du
  courriel, purgée : il sert à freiner, jamais à retrouver.
- Une inscription en doublon laisse une clé de personne orpheline : elle ne chiffre rien et ne
  nomme personne.

**10. Secret du second facteur : secret d'authentification de l'instance** (décision
d'alignement des trois kits, sur l'ADR-009 de `kit-actix`). Le secret TOTP ne passe pas par le
`Chiffreur` : il reste chiffré AES-256-GCM sous `TODO_MFA_KEY` (ADR-003), l'identifiant du compte en
donnée associée (un secret recopié sur un autre compte ne s'ouvre pas), avec rotation par
`TODO_MFA_KEY_ANCIENNES`. L'effacement de la personne le supprime : `second_factors` et
`recovery_codes` référencent le compte `ON DELETE CASCADE` (migration `0003`), le gate `effacement`
le vérifie. Une sauvegarde métier restaurée en ramène le chiffré, mais il ne sert à rien : le compte
de la personne effacée ne se retrouve plus (courriel illisible, §9). Point ouvert clos.

**11. OpenBao en mode serveur, l'application par AppRole** (gate `harness/e2e-coffre-serveur.sh`,
même nom et mêmes outils que `kit-actix` et `kit-php`). En production, OpenBao a un stockage
persistant et démarre **scellé**. `harness/secrets/coffre-serveur.sh` l'amorce une fois (initialisé,
descellé, clé maîtresse et clé d'index importées depuis le dépôt, AppRole et politique de moindre
privilège posés, jeton racine révoqué ; la clé de descellement chiffrée pour les détenteurs dans
`.secrets/`), le descelle après un redémarrage, coupe l'accès de l'application (`couper-acces` :
secret-id détruits, baux révoqués) et en émet un nouveau (`nouvel-acces`). L'application lit son
accès dans `.secrets/openbao-app.env` (mode 600), jamais en argument. Son jeton expire : elle se
reconnecte seule (un refus 401 ou 403 de l'AppRole fait une seule nouvelle connexion, puis 503).
Le jeton de l'application enveloppe, désenveloppe et calcule l'index, rien d'autre (ni lecture de
la configuration de la clé, ni export, ni rotation, ni politique). Scellé ou accès coupé : 503 dès
la requête suivante, sans donnée.

**12. La clé maîtresse naît dans le dépôt** (gate `harness/e2e-restauration-cle.sh`). Elle est
tirée par `harness/secrets/cle-maitresse.sh`, chiffrée par SOPS pour au moins deux détenteurs
(`age`, deux clés chacun, dont une identité de secours protégée par phrase de passe, `age -p`),
puis importée dans le transit (BYOK) : si OpenBao est perdu, un OpenBao neuf la réimporte et toutes
les enveloppes se rouvrent ; une rotation se fait dans le dépôt (`tourner`), puis `importer`. Les
gates jouent sur des **clés age temporaires** (`cles-temporaires.sh`), refusées vers `secrets/`
(versionné) ; les clés de production sont posées au premier déploiement protégé. L'image
`todo-kit-secrets:local` porte `sops`, `age` et le client d'OpenBao ; `harness/secrets/` est
identique dans les trois kits, au nom de la clé près.

**13. Restauration de la sauvegarde métier** (gate `harness/e2e-effacement.sh`, étape 6). Après une
perte totale (OpenBao, base métier, coffre de clés), on reconstruit depuis la sauvegarde de la base
métier, celle du coffre de clés **avec** son journal, le dépôt et **une seule** clé age d'un
détenteur : `coffre-serveur.sh reconstruire` (l'ancienne clé de descellement est archivée, pas
écrasée), puis `relever-version N` au minimum du dernier `rewrap`. Les personnes se reconnectent
par leur courriel (même clé d'index, du dépôt), une personne effacée reste effacée. Règle : la
sauvegarde métier ne se restaure jamais sans le coffre de clés qui lui correspond ou un coffre plus
récent corrigé par `replay-journal` ; restaurée seule, elle ne rend que du chiffré.

## Alternatives écartées

- **Chiffrer la base entière (TDE, disque)** : protège du vol du disque, pas d'une sauvegarde
  logique ni du backend ; n'efface personne.
- **Réécrire les sauvegardes à l'effacement** : impraticable, et faux dès qu'une copie échappe.
- **Une clé par ligne** : effacer une personne obligerait à retrouver toutes ses lignes partout.

## Conséquences

- Un projet aux nouveaux standards dépend d'OpenBao en production (disponibilité : 503 sans lui).
- La base de clés se sauvegarde **à part** de la base métier, et son journal avec soin.
- La clé maîtresse et la clé d'index vivent dans le dépôt, chiffrées (SOPS, age) : perdre toutes
  les clés age des détenteurs, c'est perdre toutes les données protégées.
- Le titre n'est plus cherchable ni triable en SQL sous `par-personne`, le courriel non plus
  (seulement retrouvable, à l'identique, par son index aveugle).
