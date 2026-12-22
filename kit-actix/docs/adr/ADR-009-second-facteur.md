# ADR-009 — Second facteur : TOTP, codes de récupération, verrouillage commun, exigence réglable

- **Statut** : proposé le 2026-12-20, à accepter par le superviseur (relecture de sécurité indépendante avant fusion, foyer#46)
- **Date** : 2026-12-20
- **Issues** : foyer#47, foyer#46 (contrat commun des trois kits)
- **Origine** : transposition de l'ADR-003 de kit-fastapi (même mécanisme, même contrat), au titre du
  nivellement des trois kits
- **Couches touchées** : Domaine, Application, Adapter (persistance sqlx, boîte AES, aléa), HTTP
  (Actix et Axum), contrat OpenAPI, îlot, harnais, déploiement (alwaysdata, k8s, atelier)

## Contexte

Un compte n'était protégé que par son mot de passe, et un jeton porteur naissait de toute session.
kit-fastapi a posé le second facteur exigé par foyer#46 ; ce kit le reprend, **à l'identique côté
contrat** (mêmes opérations, mêmes schémas, mêmes codes), pour qu'un îlot ou un client écrit contre
l'un serve contre l'autre. Ce kit a en plus deux choses que kit-fastapi n'a pas : l'identité
déléguée (OIDC) et la protection par personne (port `Chiffreur`). Cet ADR dit comment le second
facteur s'y accorde.

## Décision

1. **Connexion en deux temps.** `POST /api/auth/login` rend `{id, email, step}`. `step` vient de
   `etape_apres_mot_de_passe` (domaine, pur) : `complete` (session ouverte), `mfa` (un facteur est
   actif : session **partielle**, cookie `__Host-todo_preauth`, dix minutes) ou `enrolement`
   (aucun facteur et il est exigé : session partielle qui n'ouvre que l'enrôlement). Une session
   partielle n'ouvre que `verifySecondFactor`, `startSecondFactorEnrolment` et
   `confirmSecondFactorEnrolment` (schéma `preauthCookie`, plus la double soumission
   `X-CSRF-Token`) ; partout ailleurs elle vaut 401. Le code juste **consomme** la session
   partielle (un seul succès sous des requêtes simultanées : `DELETE … RETURNING` conditionnel)
   et ouvre une session complète neuve.
2. **TOTP (RFC 6238)** : HMAC-SHA-1, pas de 30 s, 6 chiffres, ±1 pas, comparaison en temps
   constant. Le dernier pas accepté est retenu : un pas inférieur ou égal est refusé (rejeu) par un
   `UPDATE` conditionnel. Secret de 160 bits tiré du système, montré une fois (base 32 et lien
   `otpauth://`). Vecteurs de la RFC dans les tests du domaine (SHA-1 maison, std seulement).
3. **Secret chiffré au repos** : AES-256-GCM, nonce aléatoire, l'identifiant du compte en donnée
   associée, sous la clé d'instance `TODO_MFA_KEY` (64 caractères hexadécimaux, jamais en base ni
   dans le dépôt). Chaque chiffré porte l'identifiant de sa clé (8 octets de son SHA-256) ;
   `TODO_MFA_KEY_ANCIENNES` (séparées par des virgules) garde les anciennes lisibles : la rotation
   chiffre les nouveaux enrôlements sous la nouvelle clé (réécriture des anciens : non outillée).
   **Perdre la clé ferme tous les seconds facteurs** : chaque compte se remet à zéro par
   l'opérateur.
4. **Codes de récupération** : dix, douze signes d'un alphabet sans confusion, remis une fois à la
   confirmation, conservés sous HMAC-SHA-256 à clé d'instance (`"recuperation:" + code`, sous chaque
   clé de la boîte), à usage unique (`UPDATE` conditionnel). Ils se présentent à la même route que
   le code.
5. **Verrouillage commun** : le verrou existant (SEC-K06 : cinq échecs, 60 s, doublé, plafond
   3600 s, `Retry-After`) compte aussi les codes faux, sur le **même** sujet (l'empreinte du
   courriel). Un mot de passe juste qui laisse le second facteur à passer **ne remet pas** le verrou
   à zéro : seule une authentification complète le fait. Changer de session partielle ne rend donc
   aucun essai.
6. **Exigence réglable** : `TODO_SECOND_FACTEUR` = `exige` (**défaut**), `facultatif` (un facteur
   enrôlé est exigé ; un compte sans facteur entre sur son mot de passe, sauf si le projet l'exige
   pour lui, et peut enrôler depuis sa session complète) ou `suspendu` (incident : le mot de passe
   suffit, aucun facteur n'est supprimé ; annoncé au journal de démarrage et par
   `GET /api/health`, `secondFactor`). Une autre valeur, ou l'absence de `TODO_MFA_KEY` hors
   `suspendu`, fait refuser le démarrage (code 78). **Par rôle** : le crochet
   `second_facteur_exige_pour(&Account) -> bool` (`src/http/auth.rs`, faux par défaut, le kit n'a
   pas de rôle) ; le projet le câble et règle l'instance à `facultatif`.
7. **Jeton porteur** : il ne naît que d'une session complète émise il y a moins de cinq minutes
   (`SESSION_RECENTE_S`), sinon 401 « Reconnexion requise. ». Le second facteur étant passé pour
   ouvrir la session, aucun jeton ne le contourne (amende SEC-K04 : SEC-K24).
8. **Opérateur** : `accounts reset-second-factor <courriel>` supprime le facteur, l'enrôlement en
   attente et les codes, et révoque toutes les sessions et tous les jetons du compte.

### Coexistence avec OIDC

En identité déléguée (`TODO_IDENTITE=oidc`), le second facteur est **celui du fournisseur** : c'est
lui qui authentifie, le kit ne voit jamais le mot de passe et ne doit pas redemander un code que le
fournisseur a déjà exigé (ou qu'il exige selon sa propre politique). La connexion par le
fournisseur ouvre donc une session complète ; les trois routes du second facteur répondent 403
« Second facteur délégué au fournisseur d'identité. », `GET /api/health` annonce
`secondFactor: delegue`, et `TODO_MFA_KEY` n'est pas exigée. Exiger le second facteur côté
fournisseur (politique du royaume, `acr_values`) est une décision de déploiement, pas du kit. La
commande d'opérateur et les tables restent présentes : passer de `oidc` à `interne` retrouve la
règle interne.

### Le secret TOTP ne passe pas par le `Chiffreur`

La protection par personne (ADR-002) chiffre les **données** d'une personne sous une clé à elle,
détenue par OpenBao, et l'effacement détruit cette clé. Le secret TOTP n'est pas une donnée de la
personne : c'est un secret d'**authentification** de l'instance, lu à chaque connexion. Le passer
par le `Chiffreur` lierait la connexion à OpenBao (coffre injoignable : plus personne n'entre, même
pour le réparer) et à un mode qui reste facultatif dans le kit. Il passe par une boîte à clé
d'instance, comme les empreintes de jetons. L'effacement reste complet : les deux tables tombent
avec le compte (`ON DELETE CASCADE`), et un compte protégé effacé n'a plus de facteur.

## Conséquences

- Migration réversible `0006_second_factor` (copie de la 0003 de kit-fastapi) : `second_factors`,
  `recovery_codes`, types de jeton `mfa` et `enrolement`. Pas de colonne `owner_id` : ces tables
  sont hors de la seconde barrière (ADR-008) ; elles ne sont lues que par le compte authentifié.
- Contrat 2.1.0 : `login` rend `LoginView` ; trois opérations `/api/auth/second-factor/…` ;
  `CodeInput`, `EnrolmentView`, `RecoveryCodesView` ; `Health.secondFactor` ; schéma
  `preauthCookie`. Servi à l'identique par Actix et par Axum. Client généré et îlot à jour (écrans
  « code », « enrôlement », « codes de récupération »).
- Exigences SEC-K24 (jeton depuis une session récente, secret chiffré), SEC-K25 (rejeu, codes à
  usage unique), SEC-K26 (deux temps, exigé par défaut, verrou commun), avec leurs mutants déclarés.
- Le harnais se connecte par `harness/connexion.py` (bibliothèque standard), qui enrôle un compte
  neuf ou présente le code du pas suivant le dernier accepté, en gardant la clé à côté des
  identifiants (`<identifiants>.2fa`, droits 600). Chaque gate qui démarre un serveur tire une
  `TODO_MFA_KEY` par passage ; tous restent sous `exige`, sauf `oidc` (`delegue`). Le smoke contre
  une adresse en service reçoit la clé d'un compte enrôlé (`E2E_TOTP_A`, `E2E_TOTP_B`) ou l'état
  tenu par l'appelant (`E2E_2FA_DIR`, gates `deploiement` et `k8s`).
- Déploiement : `deployer.sh` tire `TODO_MFA_KEY` sur le serveur et l'ajoute au `.env` s'il manque ;
  k8s lit le secret `kit-mfa` ; l'atelier la tire à chaque montage.
- Projet dérivé en service : générer la clé (fait par `deployer.sh`), prévenir les utilisateurs
  qu'ils enrôleront un facteur à leur prochaine connexion (ou régler `facultatif` le temps de
  prévenir), et noter qu'un client d'API doit se reconnecter pour obtenir un jeton.

## Alternatives écartées

| Option | Pourquoi non |
|---|---|
| Secret TOTP par le `Chiffreur` | Lie la connexion à OpenBao et à un mode facultatif ; l'effacement est déjà couvert par la cascade. |
| Second facteur du kit en plus de celui du fournisseur OIDC | Double demande pour l'utilisateur, sans gain : le fournisseur porte l'authentification. |
| Compteur d'essais par session partielle | Une reconnexion rouvrirait cinq essais : le compteur est celui du courriel. |
| WebAuthn seul | Plus fort contre l'hameçonnage, mais exige un appareil compatible ; TOTP est le plus petit commun des trois kits. |
| Codes de récupération sous Argon2id | Dix vérifications lentes par essai : un déni de service ; 59 bits d'aléa et la clé d'instance suffisent. |
