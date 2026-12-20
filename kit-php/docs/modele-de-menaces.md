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
| SEC-K01 | Un mot de passe n'est conservé que haché (bcrypt, format du hacheur `auto` de Symfony), jamais en clair, ni en base ni dans un journal | vol de la base | ADR-001 §2 |
| SEC-K02 | Un jeton est opaque, tiré au hasard ; seule son empreinte HMAC-SHA-256, sous une clé dérivée du secret de l'instance, est conservée | vol de la base, rejeu contre une autre instance | ADR-001 §4, amendement |
| SEC-K03 | Un jeton expire à son échéance (30 jours) et se révoque tout de suite ; émettre un jeton purge les jetons échus | jeton volé encore valide | ADR-001 §4 |
| SEC-K04 | Un client à jeton ne reçoit jamais de cookie de session | un jeton d'API transformé en session de navigateur | ADR-001 §4 |
| SEC-K05 | Compte inconnu et mauvais mot de passe : même réponse, même travail de hachage (leurre) | énumération des comptes | ADR-001 §2 |
| SEC-K06 | Cinq essais par minute et par compte (courriel normalisé), un seul compteur pour la connexion et l'émission de jeton, essai réservé avant la vérification, y compris sous des requêtes simultanées | recherche du mot de passe | ADR-001 §5 |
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
| SEC-K45 | La variante `local` (clé maîtresse dans la configuration) est refusée dès qu'une adresse publique est posée ; les accès à OpenBao (AppRole, jeton du mode dev) sont exclusifs et un accès incomplet est refusé, sans écho d'un secret | clé maîtresse en production dans un fichier ; jeton racine en production | ADR-002 §3, §8 |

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
| SEC-K34 | Un libellé est stocké tel quel et servi en JSON ; l'échappement revient à l'écran | script stocké | `tests/Unit/TodoTest.php` |

## Hors test, avec leur raison

Fichier lu par le gate : `docs/sec-hors-test.md`.
