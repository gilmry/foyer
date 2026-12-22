# Modèle de menaces du kit — kit-php

Ce que le kit promet en sécurité **avant** qu'un projet y ajoute son domaine, écrit à partir de sa
décision d'authentification (`adr/ADR-001-authentification.md`) et de l'enveloppe HTTP
(`src/Http/SecurityHeaders.php`, `src/Http/Problem.php`). Chaque exigence porte un identifiant
`SEC-Kxx` ; le test qui la prouve le cite, et le gate `trace-sec` rejoue le lien
(`bash harness/run-trace-sec.sh`).

**Numérotation.** `SEC-Kxx` est réservé au kit. Un projet numérote les siennes `SEC-` suivi de
trois chiffres, dans `docs/conception/04-architecture.md` : les deux séries ne se croisent pas, et le
gate lit les deux fichiers. Un identifiant garde le sens qu'il a dans kit-fastapi quand l'exigence
est la même ; les numéros propres à ce kit (`SEC-K23` à `SEC-K29`) ne sont pas utilisés ailleurs.
Les exigences des agents de kit-fastapi n'ont pas d'objet ici : le kit
n'a pas d'agent.

**Ce qui est menacé.** Les comptes (courriel, mot de passe), les jetons, les sessions, et les données
de chaque compte, qu'aucun autre compte ne doit lire ni modifier. **Qui menace.** Un appelant sans
compte ; un titulaire de compte qui vise les données d'un autre ; un site tiers qui pousse le
navigateur d'un titulaire ; quelqu'un qui lit la base seule.

## Socle : identité

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K01 | Un mot de passe n'est conservé que haché (Argon2id, 19 456 Kio, 2 passes, comme kit-fastapi ; un ancien bcrypt est rehaché à la connexion, foyer#48), jamais en clair, ni en base ni dans un journal | vol de la base | ADR-001 §2 |
| SEC-K02 | Un jeton est opaque, tiré au hasard ; seule son empreinte HMAC-SHA-256, sous une clé dérivée du secret de l'instance, est conservée | vol de la base, rejeu contre une autre instance | ADR-001 §4, amendement |
| SEC-K03 | Un jeton expire à son échéance (30 jours) et se révoque tout de suite ; émettre un jeton purge les jetons échus | jeton volé encore valide | ADR-001 §4 |
| SEC-K04 | Un client à jeton ne reçoit jamais de cookie de session | un jeton d'API transformé en session de navigateur | ADR-001 §4 |
| SEC-K05 | Compte inconnu et mauvais mot de passe : même réponse, même travail de hachage (leurre) | énumération des comptes | ADR-001 §2 |
| SEC-K06 | À partir du cinquième échec pour un courriel normalisé, tout essai est refusé (429 et `Retry-After`), bon mot de passe ou bon code compris, y compris sous des requêtes simultanées (essai réservé en base avant la vérification) : une minute, doublée à chaque échec, plafonnée à une heure ; les échecs s'oublient vingt-quatre heures après le dernier ; mot de passe et second facteur partagent le compteur ; un courriel verrouillé ne verrouille pas les autres | recherche du mot de passe ou du code | ADR-001 §5, ADR-003 §5 |
| SEC-K07 | Bornes avant tout travail : courriel, mot de passe (4096 octets) et jeton (256 octets, préfixe du kit) démesurés ou étrangers sont refusés sans hachage ni accès à la base | déni de service par le hachage | ADR-001 §2 |
| SEC-K08 | Sur une route protégée, un appelant sans identité reçoit 401 ; aucun cas d'usage ne s'exécute sans identité | accès anonyme | ADR-001 §1 |
| SEC-K09 | L'inscription est fermée par défaut, une valeur inconnue est refusée ; aucune migration ne pose de compte | compte à mot de passe connu | ADR-001 §3 |
| SEC-K10 | Le cookie de session est `HttpOnly`, `SameSite=Strict`, `Secure` en https ; une requête à cookie sans origine, ou d'une autre origine, est refusée (403) | requête forgée depuis un autre site | ADR-001 §5 |
| SEC-K11 | Sans secret d'instance (32 caractères au moins), aucune empreinte de jeton n'est calculée : l'instance refuse de servir l'API | empreintes sans clé | ADR-001 §4, amendement |
| SEC-K23 | Inscription ouverte : même réponse (202, même corps) que le courriel ait déjà un compte ou non | énumération des comptes par l'inscription | ADR-001 §5 |
| SEC-K24 | Une session expire côté application : 2 heures d'inactivité, 12 heures au plus | session volée encore valide | ADR-001 §5 |
| SEC-K25 | Un courriel se compare octet pour octet (collation binaire) : une variante accentuée ne désigne pas le compte d'un autre | prise du compte d'autrui par un homographe | ADR-001 §5 |
| SEC-K26 | L'application se connecte à la base par un login sans privilège global, ni `GRANT OPTION`, ni création d'utilisateur | escalade par la base | AGENTS.md, « Base du harnais » |
| SEC-K28 | Inscription limitée par adresse (10 par 10 minutes) | création de comptes en masse | ADR-001 §5 |
| SEC-K35 | Un jeton porteur ne se délivre que depuis une session ouverte il y a moins de cinq minutes ; jamais sur le seul mot de passe, jamais depuis un autre jeton porteur | jeton durable obtenu par un mot de passe volé ou une session ancienne, contournement du second facteur | ADR-003 §6, foyer#46 |
| SEC-K36 | Second facteur TOTP (RFC 6238, 30 s, 6 chiffres, un pas d'écart au plus) : le secret n'est conservé que chiffré (XChaCha20-Poly1305 sous la clé d'instance `TODO_MFA_KEY`, exigée hors `suspendu`, lié au compte, rotation par `TODO_MFA_KEY_ANCIENNES`) ; un pas accepté ne sert qu'une fois ; un code de récupération ne sert qu'une fois, conservé sous empreinte HMAC | vol de la base, rejeu d'un code observé | ADR-003 §2 à §4 |
| SEC-K37 | Connexion en deux temps : le mot de passe seul n'ouvre qu'une session partielle de dix minutes, sur un cookie à part (`kit_preauth`, cantonné aux routes du second facteur), conservée sous empreinte, qui ne sert qu'à donner le code ou à enrôler le facteur, une seule fois ; le second facteur est exigé de tous par défaut (`KIT_SECOND_FACTEUR`, crochet par compte), un enrôlement ouvert échoit à dix minutes | compte ouvert par un mot de passe volé, contournement par la session partielle | ADR-003 §1, §6 |
| SEC-K38 | Le contrat ne déclare la session partielle (`preauthCookie`) que sur les opérations du second facteur, et la vérification du code n'accepte qu'elle ; le gate `verify` (C1) rougit ailleurs | route ouverte par erreur à la session partielle | ADR-003 §7 |
| SEC-K48 | La remise à zéro du second facteur par l'opérateur (`php bin/account.php reset-second-factor`) révoque tous les jetons porteurs du compte et toutes ses sessions ouvertes avant elle (refusées à leur requête suivante), et ceux-là seulement | facteur volé : ce qu'il a ouvert lui survit | ADR-003, foyer#47 |
| SEC-K50 | Identité déléguée (`TODO_IDENTITE=oidc`, les deux adaptateurs) : code d'autorisation avec PKCE S256, état à usage unique gardé en empreinte (dix minutes), nonce comparé ; jeton d'identité signé par une clé publiée du fournisseur, algorithme asymétrique seulement (ni `none` ni HMAC), émetteur, audience, partie autorisée et échéance vérifiés ; courriel non vérifié refusé ; le compte est désigné par (émetteur, sujet), jamais rattaché par le courriel à un compte interne, et n'a ni mot de passe ni index ; connexion, inscription et second facteur locaux fermés (403) ; fournisseur injoignable : retour sans session, départ en 503 | session forgée par un jeton rejoué, d'une autre application ou d'un autre émetteur ; prise d'un compte interne par le courriel ; confusion d'algorithme | ADR-005 |
| SEC-K51 | Session de l'adaptateur vanilla en identité déléguée : cookie `kit_session` HttpOnly, SameSite=Strict (Secure en https) qui ne porte qu'un aléa, gardé en base en empreinte HMAC (`web_sessions`) ; refusée et supprimée après `session_idle` d'inactivité ou `session_max` depuis l'ouverture, si elle est antérieure à la révocation des accès du compte (SEC-K48) ou si le compte ne se lit plus (SEC-K49) ; détruite en base à la déconnexion ; requête non sûre par cookie : origine contrôlée (403) ; jeton porteur émis seulement depuis une session de moins de cinq minutes | cookie volé rejoué sans fin ; session qui survit à la déconnexion, à la révocation ou à l'effacement ; requête forgée depuis un autre site ; jeton de trente jours tiré d'une session ancienne | ADR-005 |
| SEC-K29 | L'adaptateur vanilla n'accepte aucun mot de passe : ni connexion, ni inscription, ni émission de jeton | point d'entrée à mot de passe sans limitation des essais | ADR-001 §6 |

## Socle : enveloppe HTTP

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K12 | Les en-têtes de sécurité (`nosniff`, cadre interdit, `Referrer-Policy`, HSTS en https) sont posés sur toutes les réponses, fichiers statiques et erreurs compris | inclusion en cadre, reniflage de type | `src/Http/SecurityHeaders.php` |
| SEC-K13 | Une erreur interne ou une base injoignable rend une réponse générique au format problème (500, 503), sans trace ni message du pilote | fuite d'information | ADR-001 §7 |
| SEC-K16 | Le SQL n'est jamais construit avec une valeur venue de l'appelant | injection SQL | ADR-001 §1, `AGENTS.md` |

## Socle : protection par personne (ADR-002)

Actives quand `TODO_PROTECTION=par-personne` (nouveaux standards). En `clair`, seule la seconde
moitié de SEC-K41 s'applique : une valeur déjà protégée n'est jamais servie.

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K40 | Chaque valeur protégée est chiffrée (AEAD) sous la clé de SA personne et liée à son emplacement (objet, champ) : la base métier ne contient aucun libellé en clair, un chiffré copié ailleurs ne se lit pas, la clé d'une personne ne s'ouvre pas pour une autre | base métier ou sauvegarde volée ; déplacement d'un chiffré | ADR-002 §1, §2 |
| SEC-K41 | Service de clés injoignable, accès coupé ou coffre scellé : 503, jamais une valeur servie en clair ni chiffrée, jamais une écriture en clair ; une valeur protégée lue par une instance en `clair` : 503 | repli silencieux sur le clair | ADR-002 §1, §4 |
| SEC-K42 | Effacement : les clés de la personne sont détruites D'ABORD, et chaque destruction journalisée sans donnée personnelle ; ses données deviennent illisibles partout, sauvegardes comprises ; une sauvegarde du coffre restaurée est corrigée par le rejeu du journal | droit à l'effacement contourné par une sauvegarde | ADR-002 §5 |
| SEC-K43 | Une clé de données n'est conservée qu'enveloppée par la clé maîtresse ; jamais persistée, affichée ni sérialisée en clair | vol du coffre de clés ; fuite par un journal | ADR-002 §2 |
| SEC-K44 | Après une rotation, chaque clé est réenveloppée sous la version courante par le service de clés (jamais en clair), sans ressusciter une clé détruite entre-temps ; une enveloppe ancienne volée ne s'ouvre plus une fois le minimum relevé | enveloppe volée avant la rotation | ADR-002 §6 |
| SEC-K49 | Aux nouveaux standards, le courriel d'un compte est chiffré sous la clé de SA personne (contexte `compte:<id>:email`) et retrouvé par son index aveugle (HMAC-SHA-256 `vault:v1:` sous la clé `<OPENBAO_CLE>-index`, qui ne quitte pas le transit ; dérivée en `local`) ; jamais de repli sur le clair ; un compte dont la clé est détruite est introuvable, même restauré ; `protect-existing` et `renew-keys` réécrivent aussi le courriel | sauvegarde restaurée après effacement qui rend le courriel ; énumération par la base | ADR-002 §11 |
| SEC-K45 | La variante `local` (clé maîtresse dans la configuration) est refusée dès qu'une adresse publique est posée ; les accès à OpenBao (AppRole, jeton du mode dev) sont exclusifs et un accès incomplet est refusé, sans écho d'un secret | clé maîtresse en production dans un fichier ; jeton racine en production | ADR-002 §3, §8 |
| SEC-K46 | Effacement par l'API (`DELETE /api/me`) : depuis la session du navigateur seulement, jamais par jeton porteur, sous contrôle d'origine, avec la phrase « effacer mon compte » recopiée ; ensuite la session, les jetons et le mot de passe ne valent plus rien | jeton volé ou requête forgée qui efface un compte ; effacement d'un clic | ADR-002 §5 |
| SEC-K47 | Renouvellement des clés de personne (`account.php renew-keys`) : nouvelle clé, données réécrites dessous, PUIS anciennes clés détruites (motif `compromission`, journalisées sans donnée personnelle) ; aucune donnée perdue, aucune ancienne clé gardée | clé de personne exposée (mémoire du backend) ; rotation qui perd des données | ADR-002 §6.3 |

## Démonstration : domaine Todo

Ces exigences tiennent au domaine de démonstration. **À l'amorçage d'un projet, le domaine Todo est
retiré, et cette section avec lui** : le projet reprend le schéma dans son propre modèle de menaces,
sous ses identifiants, pour chacun de ses agrégats.

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K30 | Le cloisonnement est dans le port de persistance : lire, modifier, supprimer ou lister ne rend que les objets de l'appelant, sur les deux persistances (gate `integration`) et par les deux mécanismes d'authentification (gates `e2e`) | accès à l'objet d'un autre compte | ADR-001 §1 |
| SEC-K31 | L'objet d'autrui et l'objet inexistant rendent la même réponse, octet pour octet | énumération des identifiants | ADR-001 §1 |
| SEC-K32 | Le propriétaire ne vient jamais de la requête ; un objet sans propriétaire n'existe pas | attribution d'un objet à un autre compte | ADR-001 §1 |
| SEC-K33 | Une vue ne porte ni le propriétaire ni le hachage du mot de passe | fuite par la sérialisation | ADR-001 §1 |
| SEC-K39 | Seconde barrière : la table à propriétaire est privée ; l'application lit et écrit une vue `SQL SECURITY DEFINER … WITH CHECK OPTION` qui ne rend que les lignes du propriétaire posé par SA connexion (`CONNECTION_ID()`, posé et retiré par le port) ; sans contexte, rien ; une écriture au nom d'un autre est refusée par le moteur ; avec deux comptes de base, celui de l'application n'a aucun droit sur la table privée (gates `verify` R1, `integration`) | requête de l'adaptateur qui oublie son filtre, fuite ou écriture inter-comptes | ADR-004 |
| SEC-K34 | Un libellé est stocké tel quel et servi en JSON ; l'échappement revient à l'écran | script stocké | `tests/Unit/TodoTest.php` |

## Hors test, avec leur raison

Fichier lu par le gate : `docs/sec-hors-test.md`.
