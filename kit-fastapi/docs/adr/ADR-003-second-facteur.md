# ADR-003 — Second facteur : TOTP, codes de récupération, verrouillage croissant, exigence réglable

- **Statut** : proposé le 2026-12-20, à accepter par le superviseur (relecture de sécurité indépendante avant fusion, foyer#46)
- **Date** : 2026-12-20
- **Issues** : foyer#47 (cette pile), foyer#46 (contrat commun des trois kits)
- **Couches touchées** : Domaine, Application, Adapter (persistance ×2, chiffrement, aléa), Http (FastAPI et Starlette), contrat OpenAPI, îlot, harnais, déploiement

## Contexte

L'ADR-001 protège un compte par son seul mot de passe. Un mot de passe se vole, se devine ou se
réutilise d'un site à l'autre ; derrière, toutes les données du compte. Le contrat commun des kits
(foyer#46) demande un second facteur, des codes de récupération, un verrouillage croissant et un
jeton porteur qui ne naît jamais du seul mot de passe. Il fixe aussi que l'exigence se règle par
instance. Un projet dérivé a souvent des rôles : il veut pouvoir l'exiger pour certains comptes
seulement. Le mécanisme est repris d'un projet consommateur où il est en service, rapporté au
domaine du kit.

## Décision

### 1. La connexion se fait en deux temps

Un mot de passe juste ouvre, selon l'**étape** qui suit (`second_factor.etape_apres_mot_de_passe`) :

| Étape | Quand | Ce qui est ouvert |
|---|---|---|
| `complete` | second facteur suspendu, ou facultatif et pas enrôlé | la session (cookie `__Host-todo_session`) |
| `mfa` | un facteur est enrôlé | une **session partielle** (cookie `__Host-todo_preauth`, 10 min) |
| `enrolement` | aucun facteur, et il est exigé | une session partielle, qui n'ouvre que l'enrôlement |

La réponse de `POST /api/auth/login` dit l'étape (`step`). Une session partielle n'ouvre que les
trois routes du second facteur (`verifySecondFactor`, `startSecondFactorEnrolment`,
`confirmSecondFactorEnrolment`, schéma de sécurité `preauthCookie`) : sur toute autre route, elle
vaut 401. La règle C1 du gate `verify` rougit si le contrat la déclare ailleurs. Le code juste
**consomme** la session partielle (un seul succès, même sous des requêtes simultanées) et ouvre une
session complète neuve.

### 2. TOTP (RFC 6238)

HMAC-SHA-1, pas de 30 s, 6 chiffres, un pas de tolérance de part et d'autre ; chaque pas de la
fenêtre est comparé en temps constant. Le **dernier pas accepté** est retenu par compte : un pas
inférieur ou égal est refusé (rejeu), par un seul ordre SQL conditionnel. Secret de 160 bits, tiré
du générateur du système, montré **une fois** à l'enrôlement (texte en base 32 et lien
`otpauth://`). Les vecteurs officiels de la RFC sont dans les tests unitaires.

### 3. Secret chiffré au repos

AES-256-GCM (`cryptography`), nonce aléatoire de 96 bits par chiffrement, l'identifiant du compte en
**donnée associée** (recopié sur un autre compte, le chiffré ne se déchiffre pas). La clé
d'instance `TODO_MFA_KEY` (64 caractères hexadécimaux) est **tirée sur le serveur** par
`deployer.sh`, jamais en base ni dans le dépôt. Chaque chiffré porte l'identifiant de sa clé : la
boîte accepte plusieurs clés, la première chiffre : rotation par `TODO_MFA_KEY_ANCIENNES` (anciennes
clés, lues seulement). **Perdre cette clé ferme tous les seconds facteurs** : chaque compte devra
être remis à zéro par l'opérateur.

C'est un **secret d'authentification de l'instance**, pas une donnée de la personne : sous la
protection par personne (ADR-005 §10), il ne passe pas par le `Chiffreur` et reste sous
`TODO_MFA_KEY`, comme dans `kit-actix` (ADR-009) et `kit-php`. L'effacement de la personne le
supprime avec son compte (`second_factors` et `recovery_codes` en `ON DELETE CASCADE`, migration
`0003`).

### 4. Codes de récupération

Dix, de douze signes d'un alphabet sans confusion (environ 59 bits chacun), remis **une fois** à la
confirmation de l'enrôlement, conservés sous **empreinte HMAC-SHA-256 à clé d'instance**, comme les
jetons. Un code sert une fois (ordre SQL conditionnel). Ils remplacent le code de l'application à
la même route. Écart au contrat commun, gardé : #46 demande SHA-256 nu ; l'empreinte à clé
d'instance (ADR-001 §2) empêche, avec une copie de la base, d'essayer les codes hors ligne.

### 5. Verrouillage croissant, un seul compteur

Par courriel (son empreinte) : à partir du **cinquième échec**, tout essai est refusé **60 s** ;
chaque échec suivant **double** l'attente, **plafonnée à 3600 s**. `Retry-After` dit l'attente. Les
codes faux du second facteur sont des échecs du **même** compteur que le mot de passe : changer de
session partielle ne donne pas cinq nouveaux essais. Les échecs s'oublient 24 h après le dernier,
ou à la première connexion complète. L'essai est réservé avant toute vérification (ADR-001 §4) :
douze essais simultanés n'en vérifient pas plus que le seuil. Un mot de passe juste qui laisse le
second facteur à passer **n'efface pas** les échecs.

### 6. L'exigence se règle : par instance, et par compte si le projet le décide

`TODO_SECOND_FACTEUR` :

- `exige` (**défaut**, foyer#46) : tout compte enrôle un facteur à sa première connexion, puis le
  présente ;
- `facultatif` : un facteur enrôlé est toujours exigé ; un compte sans facteur entre sur son mot de
  passe, **sauf si le projet l'exige pour lui** ; il peut enrôler un facteur depuis sa session ;
- `suspendu` : l'opérateur suspend l'exigence (facteur perdu en masse, incident) ; le mot de passe
  suffit. La suspension est journalisée au démarrage et visible sur `GET /api/health`
  (`secondFactor`). Elle ne supprime aucun facteur : à sa levée, chacun retrouve le sien.

Un réglage inconnu fait refuser le démarrage. **Exiger pour un rôle** : le kit n'a pas de rôle.
`LogIn` reçoit `required_for(account) -> bool` (par défaut : jamais) ; le projet qui a des rôles le
câble dans `app/http/common.py` (par exemple : vrai pour un compte d'administration), et règle
l'instance à `facultatif`. Sous `exige`, la fonction est sans effet ; sous `suspendu`, aussi.

### 7. Jeton porteur

Amendement de l'ADR-001 du même jour : le jeton naît d'une session complète ouverte il y a moins de
cinq minutes. Le second facteur étant passé pour l'ouvrir, aucun jeton ne contourne le second
facteur.

### 8. L'opérateur

`python -m app.accounts reset-second-factor <courriel>` supprime le facteur, l'enrôlement en
attente et les codes, et révoque toutes les sessions et tous les jetons du compte : la prochaine
connexion repart de l'enrôlement (sous `exige`).

## Conséquences

- Migration réversible `0003_second_factor` : `second_factors`, `recovery_codes`, types de jeton
  `mfa` et `enrolement`.
- Contrat : `login` rend `{id, email, step}` ; trois opérations `/api/auth/second-factor/…` ;
  schéma de sécurité `preauthCookie` ; `Health.secondFactor`. Client généré et îlot à jour (écrans
  « code », « enrôlement », « codes de récupération »).
- Le harnais se connecte par `harness/connexion.py`, qui enrôle un compte neuf et calcule les codes ;
  chaque connexion consomme un pas : il attend le pas suivant quand il le faut. Le smoke contre une
  adresse en service reçoit la clé TOTP d'un compte déjà enrôlé par l'environnement
  (`E2E_TOTP_A`, `E2E_TOTP_B`), ou enrôle un compte neuf.
- Un projet dérivé en service qui reprend ce changement : `deployer.sh` ajoute `TODO_MFA_KEY` au
  `.env` s'il manque ; à la première connexion, chaque compte enrôle son facteur (ou régler
  `facultatif` le temps de prévenir).

## Hors de cette pile (suite de foyer#47)

Invitation et réinitialisation par lien à usage unique, boîte d'envoi et SMTP, inscription à
réponse identique, commande d'invitation. Le verrouillage, les consommations atomiques et
l'empreinte à clé d'instance décrits ici sont ceux que ces liens réutiliseront.

## Alternatives écartées

| Option | Pourquoi non |
|---|---|
| WebAuthn seul | Plus fort contre l'hameçonnage, mais exige un appareil compatible et un parcours de secours ; TOTP est le plus petit commun des trois kits. À ajouter comme second facteur alternatif. |
| Codes de récupération sous Argon2id | Dix vérifications Argon2 par essai : un déni de service bon marché ; 59 bits d'aléa n'ont pas besoin d'un hachage lent, la clé d'instance suffit. |
| Compteur d'essais par session partielle | Une reconnexion rouvrirait cinq essais : le compteur est celui du courriel. |
| Exigence par compte stockée en base | Le kit n'a pas de rôle ; une fonction câblée par le projet laisse sa politique dans son code, relue en revue. |
