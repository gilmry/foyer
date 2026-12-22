# ADR-003 — Second facteur : TOTP, codes de récupération, verrouillage croissant, exigence réglable

- **Statut** : proposé le 2026-12-20, à accepter par le superviseur (relecture de sécurité indépendante avant fusion, foyer#46)
- **Date** : 2026-12-20
- **Issues** : foyer#48 (kit-php), foyer#46 (contrat commun des trois kits) ; mécanisme repris de kit-fastapi (son ADR-003)
- **Couches touchées** : Domaine, Application, Adapter (PDO, chiffrement, aléa, compteur d'essais), Http (API Platform), contrat OpenAPI, îlot, harnais

## Contexte

L'ADR-001 protège un compte par son seul mot de passe, et `POST /api/tokens` délivrait un jeton
porteur de trente jours sur le seul mot de passe. Le contrat commun des kits (foyer#46) demande un
second facteur, des codes de récupération, un verrouillage croissant et un jeton qui ne naît jamais
du seul mot de passe, exigés par défaut et réglables par instance. kit-fastapi l'a fait le premier ;
kit-php en reprend **les mêmes opérations, les mêmes schémas de contrat et les mêmes règles**, pour
qu'un îlot et un harnais passent d'un kit à l'autre. Ce qui diffère est dit ci-dessous (« Écarts
avec kit-fastapi »).

## Décision

### 1. La connexion se fait en deux temps

Un mot de passe juste (`POST /api/login`, pare-feu `main`, `json_login`) ouvre, selon l'**étape**
(`SecondFactorRules::etape`) :

| Étape | Quand | Ce qui est ouvert |
|---|---|---|
| `complete` | second facteur suspendu, ou facultatif et pas enrôlé | la session (`kit_session`) |
| `mfa` | un facteur est enrôlé | une **session partielle** (cookie `kit_preauth`, 10 min) |
| `enrolement` | aucun facteur, et il est exigé | une session partielle, qui n'ouvre que l'enrôlement |

La réponse dit l'étape (`LoginView.step`). Sur `mfa` et `enrolement`, `AuthenticationResponder`
retire le jeton de sécurité et invalide la session Symfony avant de répondre : le cookie de session
n'est jamais posé sur le seul mot de passe. La session partielle est un jeton opaque de 32 octets,
conservé **sous empreinte** (HMAC du secret d'instance, table `preauth_sessions`), posé dans un
cookie `HttpOnly`, `SameSite=Strict`, `Secure` en https, de chemin `/api/auth/second-factor` : le
navigateur ne l'envoie nulle part ailleurs. Elle n'ouvre que les trois routes du second facteur
(`verifySecondFactor`, `startSecondFactorEnrolment`, `confirmSecondFactorEnrolment`, schéma de
sécurité `preauthCookie`) ; la règle C1 du gate `verify` rougit si le contrat la déclare ailleurs.
Le code juste la **consomme** (un seul `DELETE` conditionnel : un seul succès sous des requêtes
simultanées) et ouvre une session complète neuve par `Security::login`, puis efface le cookie.

### 2. TOTP (RFC 6238)

HMAC-SHA-1, pas de 30 s, 6 chiffres, un pas de tolérance de part et d'autre, chaque pas comparé en
temps constant (`Domain/Account/Totp`). Le **dernier pas accepté** est retenu par compte ; un pas
inférieur ou égal est refusé (rejeu), par un `UPDATE … WHERE dernier_pas < ?` conditionnel. Secret
de 160 bits (`random_bytes`), montré **une fois** à l'enrôlement (base 32 et lien `otpauth://`).
Les vecteurs de l'annexe B de la RFC sont dans `tests/Unit/TotpTest.php`. SHA-1 est accepté au
tri du SAST, raison écrite dans `harness/sast/TRIAGE.md`.

### 3. Secret chiffré au repos

XChaCha20-Poly1305 (libsodium, `Adapter/Account/SodiumSecretBox`), nonce aléatoire de 192 bits,
l'identifiant du compte en **donnée associée** : recopié sur un autre compte, le chiffré ne s'ouvre
pas. Clé : la **clé d'instance du second facteur** `TODO_MFA_KEY` (clé `mfa_key`, 64 caractères
hexadécimaux, jamais en base ni dans le dépôt), comme kit-actix (ADR-009) et kit-fastapi. C'est un
secret d'authentification de l'instance, **pas** une donnée de la personne : il n'est pas chiffré
par le Chiffreur de la personne (ADR-002), et il disparaît avec le compte (`ON DELETE CASCADE`,
migration 0005). Chaque chiffré (préfixe `sf2:`) porte l'identifiant de sa clé (8 octets de son
SHA-256) ; `TODO_MFA_KEY_ANCIENNES` (clé `mfa_key_anciennes`, séparées par des virgules) garde les
anciennes lisibles : la rotation chiffre les nouveaux enrôlements sous la nouvelle clé (réécriture
des anciens : non outillée). Hors `suspendu`, la clé est **exigée** : sans elle, aucun des deux
adaptateurs ne sert l'API (`Front`, pendant du refus de démarrer de kit-actix) ; sous `suspendu`
sans clé, l'enrôlement répond 409. **Perdre la clé ferme tous les seconds facteurs** : chaque
compte se remet à zéro par l'opérateur. Changer `secret` ne les touche plus. Le harnais la tire
(`var/harness/kit.env`, cible jetable, atelier) ; `deployer.sh` la tire **sur le serveur**
(`.mfakey`, droits 600, lue par `config.php`) et l'ajoute à une configuration plus ancienne
qu'elle.

### 4. Codes de récupération

Dix, de douze signes de `abcdefghjkmnpqrstuvwxyz23456789` (environ 59 bits chacun), montrés
**une fois** à la confirmation de l'enrôlement (`xxxx-xxxx-xxxx`, casse et tirets indifférents à
la saisie), conservés sous **empreinte HMAC-SHA-256 à clé d'instance**, liée au compte. Un code sert
une fois (`DELETE` conditionnel). Ils remplacent le code de l'application, à la même route.

**Pas d'Argon2id ici**, alors que foyer#48 cite Argon2id : dix vérifications Argon2 par essai
feraient un déni de service bon marché, et 59 bits d'aléa n'ont pas besoin d'un hachage lent, la
clé d'instance suffit (une copie de la base ne permet pas d'essayer les codes hors ligne). C'est le
choix de kit-fastapi. Argon2id vaut pour les **mots de passe** (choisis par une personne, donc
faibles) : voir « Hors de cette pile ».

### 5. Verrouillage croissant, un seul compteur

Par courriel normalisé (`compte:<courriel>`, table `attempt_windows`, la même que l'ADR-001) : à
partir du **cinquième échec**, tout essai est refusé **60 s** ; chaque échec suivant **double**
l'attente, **plafonnée à 3600 s** ; `Retry-After` la dit. Les codes faux sont des échecs du
**même** compteur que le mot de passe : une nouvelle session partielle ne rend pas cinq essais.
L'essai est **réservé avant** la vérification (`AttemptCounter::reserveFailure`, sous verrou de
ligne) : douze essais simultanés n'en vérifient pas plus que le seuil. Un essai refusé par le
verrou ne le prolonge pas. Les échecs s'oublient 24 h après le dernier, ou à une connexion
complète. Un mot de passe juste qui laisse le second facteur à passer **n'efface pas** les échecs
(`LoginLimiter::reset` rend seulement la réservation).

### 6. L'exigence se règle : par instance, et par compte si le projet le décide

`second_factor` (`KIT_SECOND_FACTEUR`) : `exige` (**défaut**), `facultatif` (un facteur enrôlé est
toujours exigé, un compte sans facteur entre sur son mot de passe sauf si le projet l'exige pour
lui, il peut enrôler depuis sa session), `suspendu` (incident : le mot de passe suffit, rien n'est
supprimé ; visible sur `GET /api/health`, champ `secondFactor`). Une valeur inconnue fait refuser
la configuration. **Exiger pour un rôle** : le kit n'a pas de rôle ; `SecondFactorService` reçoit
`requisPour(Account): bool` (par défaut : jamais), que le projet câble dans `Adapter/Services` et
règle l'instance à `facultatif`.

### 7. Jeton porteur

`POST /api/tokens` n'accepte plus d'identifiants : il exige une session complète ouverte il y a
moins de **cinq minutes** (`_kit_auth_at` en session) et un en-tête `Origin` admis ; un jeton
porteur n'en fabrique pas d'autre. Le second facteur étant passé pour ouvrir la session, aucun
jeton ne le contourne. Le pare-feu `token_issue` et `TokenIssueResponder` disparaissent.
`php bin/account.php token` (canal d'exploitation, sur le serveur) reste.

### 8. L'opérateur

`php bin/account.php reset-second-factor <courriel>` supprime le facteur, l'enrôlement en attente,
les codes et les sessions partielles du compte : la prochaine connexion repart de l'enrôlement.

## Écarts avec kit-fastapi

| Point | kit-fastapi | kit-php | Pourquoi |
|---|---|---|---|
| Chiffrement du secret TOTP | AES-256-GCM sous `TODO_MFA_KEY` | XChaCha20-Poly1305 sous `TODO_MFA_KEY` (même clé, même rotation par `TODO_MFA_KEY_ANCIENNES`, même donnée associée) | libsodium est dans PHP, comme pour le Chiffreur (ADR-002, point 1). |
| Empreinte des codes de récupération | HMAC sous la clé du second facteur | HMAC sous la clé des jetons (`TokenFingerprint`, dérivée de `secret`) | Écart conservé : changer `secret` invalide donc aussi les codes de récupération restants (le facteur TOTP, lui, reste). |
| Cookies | `__Host-todo_session`, `__Host-todo_preauth` | `kit_session`, `kit_preauth` (chemin `/api/auth/second-factor`) | Noms de l'ADR-001 du kit ; le préfixe `__Host-` exige `Path=/`, incompatible avec le cantonnement par chemin. |
| `reset-second-factor` | révoque aussi sessions et jetons | révoque aussi sessions et jetons (SEC-K48, depuis le 2026-12-22) | Plus d'écart. |
| Adaptateur vanilla | — (Starlette sert le second facteur) | ne sert pas le second facteur | En identité interne, vanilla n'a ni connexion par mot de passe ni session (ADR-001 §6) : rien à protéger par un second facteur ; ses jetons viennent de `bin/account.php token`. En identité déléguée, le second facteur est celui du fournisseur (ADR-005), comme sur apiplatform. |

## Conséquences

- Migration réversible `0005_second_factor` : `second_factors`, `recovery_codes`,
  `preauth_sessions`.
- Contrat : `login` rend `LoginView {id, email, step}` ; trois opérations
  `/api/auth/second-factor/…` (`CodeInput`, `EnrolmentView`, `RecoveryCodesView`) ; schéma
  `preauthCookie` ; `issueToken` en `sessionCookie` sans corps ; `Health.secondFactor`. Client
  généré et îlot à jour (écrans « code », « enrôlement », « codes de récupération »), trois goldens.
- Harnais : `harness/connexion.py` (repris de kit-fastapi, chemins du kit) enrôle un compte neuf et
  calcule les codes ; `e2e_session` dans `lib-e2e.sh` ; le smoke contre une adresse en service garde
  la clé TOTP et le dernier pas dans `E2E_ETAT_2FA`.
- ⚠️ Projet dérivé en service qui reprend ce changement : la migration `0005` passe au déploiement ;
  à la première connexion, chaque compte enrôle son facteur (ou régler `facultatif` le temps de
  prévenir) ; tout client qui appelait `POST /api/tokens` avec un mot de passe doit ouvrir une
  session d'abord.

## Hors de cette pile

- **Argon2id pour les mots de passe** (foyer#48) : fait le 2026-12-22 (ADR-001 §2), rehachage à la
  connexion, leurre de SEC-K05 en Argon2id aux mêmes réglages. Les codes de récupération restent
  sous HMAC à clé d'instance (alternative écartée ci-dessous), comme kit-fastapi et kit-actix.
- **Remise à zéro par l'opérateur** (2026-12-22, SEC-K48) : `reset-second-factor` révoque aussi
  tous les jetons porteurs du compte et ses sessions ouvertes avant elle (colonne
  `accounts.sessions_revoquees_a`, migration 0007, comparée à chaque requête par
  `SecurityUser::isEqualTo`), comme kit-fastapi et kit-actix.
- Liens à usage unique (invitation, réinitialisation), envoi de courriel : suite de foyer#47.

## Alternatives écartées

| Option | Pourquoi non |
|---|---|
| WebAuthn seul | Exige un appareil compatible et un parcours de secours ; TOTP est le plus petit commun des trois kits. |
| Codes de récupération sous Argon2id | Déni de service bon marché (dix vérifications lentes par essai), sans gain : 59 bits d'aléa et une clé d'instance. |
| Session partielle dans la session Symfony | Elle se confondrait avec la session complète (même cookie, même pare-feu) ; un cookie à part, cantonné par chemin, ne peut rien ouvrir d'autre. |
| Compteur d'essais par session partielle | Une reconnexion rouvrirait cinq essais. |
