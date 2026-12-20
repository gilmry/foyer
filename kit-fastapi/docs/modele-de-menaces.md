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
| SEC-K06 | Cinq échecs en quinze minutes pour un courriel : tout essai est refusé, bon mot de passe compris, y compris sous des requêtes simultanées ; un courriel verrouillé ne verrouille pas les autres | recherche du mot de passe | ADR-001 §4 |
| SEC-K07 | Bornes avant tout travail : une valeur démesurée ou non stockable est refusée sans hachage ni accès à la base | déni de service par le hachage | ADR-001 §4 |
| SEC-K08 | Sur une route protégée, un appelant sans identité reçoit 401, quel que soit son corps | accès anonyme | ADR-001 §4 |
| SEC-K09 | L'inscription est fermée par défaut ; aucune migration ne pose de compte | compte à mot de passe connu | ADR-001 §5 |
| SEC-K10 | Le cookie de session est `__Host-`, `Secure`, `HttpOnly`, `SameSite` ; une requête à cookie d'une autre origine est refusée | requête forgée depuis un autre site | ADR-001 §1 |
| SEC-K35 | Un jeton porteur ne se délivre que depuis une session ouverte il y a moins de cinq minutes ; jamais sur le seul mot de passe, jamais depuis un autre jeton porteur | jeton durable obtenu par un mot de passe volé ou une session ancienne, contournement du second facteur | ADR-001 (amendement du 2026-12-20), foyer#46 |
| SEC-K11 | Hors développement, l'application refuse de démarrer sans clé d'instance ni adresse publique | empreintes sans clé, origine non vérifiable | ADR-001, conséquences |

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
| SEC-K31 | L'objet d'autrui et l'objet inexistant rendent la même réponse | énumération des identifiants | ADR-001 §4 |
| SEC-K32 | Le propriétaire ne vient jamais de la requête ; un objet sans propriétaire n'existe pas | attribution d'un objet à un autre compte | ADR-001 §6 |
| SEC-K33 | Une vue ne porte ni le propriétaire ni le hachage du mot de passe | fuite par la sérialisation | ADR-001 §6 |
| SEC-K34 | Un libellé est stocké tel quel et servi en JSON ; l'échappement revient à l'écran | script stocké | `tests/unit/test_todo.py` |

## Hors test, avec leur raison

Fichier lu par le gate : `docs/sec-hors-test.md`.
