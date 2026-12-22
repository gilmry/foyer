# Modèle de menaces du kit — kit-fastapi

Ce que le kit promet en sécurité **avant** qu'un projet y ajoute son domaine, écrit à partir de ses
décisions (`adr/ADR-001-authentification.md`, `adr/ADR-002-agents-mcp.md`) et de l'enveloppe HTTP
(`app/http/hardening.py`). Chaque exigence porte un identifiant `SEC-Kxx` ; le test qui la prouve
le cite, et le gate `trace-sec` rejoue le lien (`bash harness/run-trace-sec.sh`).

**Numérotation.** `SEC-Kxx` est réservé au kit. Un projet numérote les siennes `SEC-` suivi de
trois chiffres, dans `docs/conception/04-architecture.md` : les deux séries ne se croisent pas, et le
gate lit les deux fichiers.

**Ce qui est menacé.** Les comptes (courriel, mot de passe), les jetons, et les données de chaque
compte, qu'aucun autre compte ne doit lire ni modifier. **Qui menace.** Un appelant sans compte ;
un titulaire de compte qui vise les données d'un autre ; un texte piégé lu par un agent.

## Socle : identité

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K01 | Un mot de passe n'est conservé que haché (Argon2id), jamais en clair | vol de la base | ADR-001 §3 |
| SEC-K02 | Un jeton est opaque ; seule son empreinte HMAC, sous la clé de l'instance, est conservée | vol de la base, rejeu | ADR-001 §2 |
| SEC-K03 | Un jeton expire à son échéance et se révoque tout de suite à la déconnexion | jeton volé encore valide | ADR-001 §2 |
| SEC-K04 | Un jeton de session ne vaut pas jeton porteur, et inversement | détournement d'un cookie en accès d'API | ADR-001 §1 |
| SEC-K05 | Compte inconnu et mauvais mot de passe : même réponse, même travail de hachage | énumération des comptes | ADR-001 §4 |
| SEC-K06 | À partir du cinquième échec pour un courriel, tout essai est refusé (429 et `Retry-After`), bon mot de passe ou bon code compris, y compris sous des requêtes simultanées : une minute, doublée à chaque échec, plafonnée à une heure ; les échecs s'oublient vingt-quatre heures après le dernier ; mot de passe et second facteur partagent le compteur ; un courriel verrouillé ne verrouille pas les autres | recherche du mot de passe ou du code | ADR-001 §4, ADR-003 §5 |
| SEC-K07 | Bornes avant tout travail : une valeur démesurée ou non stockable est refusée sans hachage ni accès à la base | déni de service par le hachage | ADR-001 §4 |
| SEC-K08 | Sur une route protégée, un appelant sans identité reçoit 401, quel que soit son corps | accès anonyme | ADR-001 §4 |
| SEC-K09 | L'inscription est fermée par défaut ; aucune migration ne pose de compte | compte à mot de passe connu | ADR-001 §5 |
| SEC-K10 | Le cookie de session est `__Host-`, `Secure`, `HttpOnly`, `SameSite` ; une requête à cookie d'une autre origine est refusée | requête forgée depuis un autre site | ADR-001 §1 |
| SEC-K35 | Un jeton porteur ne se délivre que depuis une session ouverte il y a moins de cinq minutes ; jamais sur le seul mot de passe, jamais depuis un autre jeton porteur | jeton durable obtenu par un mot de passe volé ou une session ancienne, contournement du second facteur | ADR-001 (amendement du 2026-12-20), foyer#46 |
| SEC-K36 | Second facteur TOTP (RFC 6238, 30 s, 6 chiffres, un pas d'écart au plus) : le secret n'est conservé que chiffré (AES-256-GCM, clé `TODO_MFA_KEY` distincte de la clé d'instance, lié au compte) ; un pas accepté ne sert qu'une fois ; un code de récupération ne sert qu'une fois, conservé sous empreinte | vol de la base, rejeu d'un code observé | ADR-003 §2 à §4 |
| SEC-K37 | Connexion en deux temps : le mot de passe seul n'ouvre qu'une session partielle de dix minutes, sur un cookie à part, qui ne sert qu'à donner le code ou à enrôler le facteur ; le second facteur est exigé de tous par défaut (réglage `TODO_SECOND_FACTEUR`, crochet par compte), un enrôlement ouvert ne se confirme qu'une fois | compte ouvert par un mot de passe volé, contournement par la session partielle | ADR-003 §1, §6 |
| SEC-K38 | Le contrat ne déclare la session partielle (`preauthCookie`) que sur les opérations du second facteur ; le gate `verify` (C1) rougit ailleurs | route ouverte par erreur à la session partielle | ADR-003 §7 |
| SEC-K11 | Hors développement, l'application refuse de démarrer sans clé d'instance ni adresse publique | empreintes sans clé, origine non vérifiable | ADR-001, conséquences |

## Socle : identité déléguée

Sous `TODO_IDENTITE=oidc` (ADR-006) ; en mode `interne` (le défaut), ses routes répondent 404.

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K46 | Le flux est le code d'autorisation avec PKCE S256, mené par le serveur : l'état (rangé en empreinte), le vérificateur et le nonce sont tirés par demande, valent dix minutes et ne servent qu'une fois ; un retour rejoué, un état forgé ou absent ne donnent aucune session (gates `unit`, `oidc`) | interception du code, rejeu du retour, falsification de requête au retour | ADR-006 §2 |
| SEC-K47 | Le jeton d'identité n'est retenu que signé par une clé publique du fournisseur, en algorithme asymétrique (ni `none`, ni HMAC), pour le bon émetteur, la bonne audience, non échu, avec le nonce de la demande ; un courriel que le fournisseur dit non vérifié est refusé (gates `unit`, `oidc`) | jeton forgé ou d'un autre client, prise de compte par un courriel non vérifié | ADR-006 §3 |
| SEC-K48 | Un compte délégué est désigné par (émetteur, sujet), sans mot de passe ni index de courriel : jamais rattaché par son courriel à un compte interne, jamais ouvert par un mot de passe (gates `unit`, `integration`, `oidc`) | prise d'un compte interne par un compte du fournisseur au même courriel | ADR-006 §4 |
| SEC-K49 | En identité déléguée, la connexion et l'inscription par mot de passe et les routes du second facteur répondent 403 ; le second facteur est celui du fournisseur (`secondFactor: delegue`) (gates `unit`, `oidc`) | contournement du fournisseur par l'ancienne porte | ADR-006 §5, ADR-003 |

## Socle : protection par personne

Aux **nouveaux standards** (`TODO_PROTECTION=par-personne`) ; aux anciens (`clair`, le défaut), les
champs restent en clair et l'effacement est la suppression des lignes (ADR-005 §1).

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K40 | Un champ personnel n'est rangé que chiffré (AES-256-GCM) sous la clé de **sa** personne, lié à sa ligne (contexte en donnée associée) ; la clé n'est rangée qu'enveloppée par le service de clés, dans une base séparée de la base métier ; la clé d'autrui est introuvable (gates `unit`, `chiffrement`) | vol de la base métier ou du backend, recopie d'un chiffré sur une autre ligne | ADR-005 §2, §3 |
| SEC-K41 | Service de clés ou coffre injoignable, accès révoqué : 503, jamais de clair ni de donnée prise pour effacée ; le cache court ne sert que pendant son TTL et se vide sur un refus du service (gates `unit`, `chiffrement`) | lecture en clair par contournement, cache qui survit à une révocation | ADR-005 §3 |
| SEC-K42 | Droit à l'effacement : depuis une session de navigateur et avec la phrase de confirmation, les clés de la personne sont détruites **d'abord**, journalisées sans donnée personnelle, puis son compte ; une sauvegarde de la base métier ne rend plus rien de lisible, une sauvegarde du coffre est corrigée par le journal (gates `unit`, `effacement`) | donnée d'une personne effacée qui revient d'une sauvegarde | ADR-005 §5, §7 |
| SEC-K43 | Rotation : les clés se réenveloppent sous la version courante de la clé maîtresse, sans exister en clair hors du service, puis la version minimale se relève ; renouvellement sur compromission : données réécrites sous une nouvelle clé avant la destruction des anciennes (gates `unit`, `effacement`) | clé maîtresse ancienne compromise, clé de personne divulguée | ADR-005 §6 |
| SEC-K44 | Le courriel d'un compte n'est rangé que chiffré sous la clé de sa personne ; on le retrouve par son **index aveugle** (HMAC-SHA-256 sous une clé d'index qui ne quitte pas le service de clés), jamais par le clair ; sans clé d'index, refus (503), jamais de repli sur le clair ; un compte dont la clé est détruite est introuvable, même restauré d'une sauvegarde (gates `unit`, `integration`, `effacement`) | vol de la base métier (annuaire des courriels), compte d'une personne effacée qui revient d'une sauvegarde | ADR-005 §9 |

## Socle : enveloppe HTTP

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K12 | Les en-têtes de sécurité sont posés sur toutes les réponses, erreurs comprises | inclusion en cadre, reniflage de type | `app/http/hardening.py` |
| SEC-K13 | Une erreur interne rend une réponse 500 générique, sans trace ni message du pilote | fuite d'information | ADR-001 §4 |
| SEC-K14 | Un corps de requête est borné, et refusé sans lecture illimitée | épuisement de la mémoire | ADR-001 §4 |
| SEC-K15 | Une entrée non stockable (octet NUL, demi-codet isolé) est une entrée invalide, jamais une erreur 500 | erreur 500 déclenchable par l'appelant | `app/domain/text.py` |
| SEC-K22 | Une erreur de validation ne répète jamais le mot de passe reçu | fuite du secret par la réponse ou le journal | relevé au rapprochement : le test existait, l'exigence n'était écrite nulle part |
| SEC-K16 | Le SQL n'est jamais construit avec une valeur venue de l'appelant | injection SQL | ADR-001 §6 |

## Socle : agents

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K17 | Une session MCP est refusée sans jeton valide ; il n'existe pas de jeton de service | accès anonyme par l'agent | ADR-002 |
| SEC-K18 | L'agent d'une personne ne lit ni ne modifie rien d'une autre | contournement du cloisonnement par l'agent | ADR-002 |
| SEC-K19 | Un texte piégé lu dans une donnée ne fait pas sortir l'agent de son périmètre | injection de prompt indirecte | ADR-002 |
| SEC-K20 | Un geste irréversible reste une proposition : l'agent ne l'exécute pas | action destructrice déclenchée par un texte | ADR-002 |
| SEC-K21 | Les traces de l'agent ne portent ni jeton ni contenu | fuite par les journaux | ADR-002 |

## Démonstration : domaine Todo

Ces exigences tiennent au domaine de démonstration. **À l'amorçage d'un projet, le domaine Todo est
retiré, et cette section avec lui** : le projet reprend le schéma dans son propre modèle de menaces,
sous ses identifiants, pour chacun de ses agrégats.

| Id | Exigence | Menace écartée | Source |
|---|---|---|---|
| SEC-K30 | Le cloisonnement est dans le port de persistance : lire, modifier, supprimer ou lister ne rend que les objets de l'appelant, sur les deux persistances (gate `integration`, écrit opération par opération), et sur **chaque** opération du contrat à la couche HTTP (doubles en mémoire) | accès à l'objet d'un autre compte | ADR-001 §6 |
| SEC-K39 | Seconde barrière en base : toute table à propriétaire est sous politique de ligne **forcée**, unique et exacte (lecture et écriture au propriétaire déclaré pour la transaction par le port), `TRUNCATE` y est refusé, le login n'a pas `BYPASSRLS` ; une requête qui oublie le filtre ne voit et ne touche que les lignes de l'appelant (gate `integration` sur le schéma migré, règle R1 de `verify` sur les migrations) | fuite ou écrasement des objets de tous par une requête sans filtre | ADR-004 |
| SEC-K31 | L'objet d'autrui et l'objet inexistant rendent la même réponse | énumération des identifiants | ADR-001 §4 |
| SEC-K32 | Le propriétaire ne vient jamais de la requête ; un objet sans propriétaire n'existe pas | attribution d'un objet à un autre compte | ADR-001 §6 |
| SEC-K33 | Une vue ne porte ni le propriétaire ni le hachage du mot de passe | fuite par la sérialisation | ADR-001 §6 |
| SEC-K34 | Un libellé est stocké tel quel et servi en JSON ; l'échappement revient à l'écran | script stocké | `tests/unit/test_todo.py` |

## Hors test, avec leur raison

Fichier lu par le gate : `docs/sec-hors-test.md`.
