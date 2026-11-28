---
titre: L'enforcement, les trois anneaux
resume: Ce qui contraint vraiment l'agent, et où chaque contrainte doit vivre pour qu'on puisse en répondre.
sources: skills/enforcement.md, skills/gates.md
---
# L'enforcement : les trois anneaux

Les fichiers Markdown orientent. Ce deck décrit ce qui **contraint**.

---
## Le principe

> L'enforcement n'est fiable que s'il est **hors de portée de la chose qu'il contraint**.

- Un blocage qui s'exécute dans le runtime de l'agent est nécessaire, mais **contournable**.
- Le seul enforcement dont on *répond* est celui que l'agent **ne peut pas atteindre**.

---
## Anneau 1 : les permissions

Déclaratif : chaque outil est `allow`, `ask` ou `deny`, par motif (la dernière règle qui correspond l'emporte).

```json
"bash": { "*": "ask", "git *": "allow",
          "git push *": "deny", "rm -rf *": "deny" }
```

Une organisation peut pousser des défauts communs que le poste local ne fait qu'étendre.

C'est le **confort** et les garde-fous courants.

---
## Anneau 2 : le plugin

Programmatique : avant chaque outil, inspecter la commande ou le diff réel, et lever une erreur.

- commit refusé si les gates ne sont pas verts ;
- édition refusée sur une frontière irréversible ;
- après chaque outil, une trace d'audit.

**Limite à ne jamais oublier** : ces hooks n'interceptent pas les **sous-agents**. Un agent peut contourner la politique en déléguant. Défense en profondeur, **pas une garantie**.

---
## Anneau 3 : le substrat

Hors de portée de l'agent et de ses sous-agents :

- **hooks Git** pre-commit et pre-push (au poste, seul le gate secrets bloque : rapide et hors ligne) ;
- **la CI** rejoue tout ; rien ne fusionne sans elle ;
- **la protection de branche**, côté serveur ;
- la **release signée GO** par l'humain avant la fusion sur `main` ;
- le **bac à sable** : montages en lecture seule, liste blanche réseau, permissions système ;
- un **contexte propre** : `CLAUDE.md` / `AGENTS.md` courts.

---
## La règle de placement

| Contrainte | Anneau |
|---|---|
| Confort, garde-fous courants (rm, push, édition hors scope) | 1 |
| Gate calculé (commit sans test, secret, frontière) | 2, avec un miroir en 3 |
| **Tout point irréversible** (push sur la branche de vérité, migration de schéma…) | **3, obligatoire** |
| Audit, trace | 2 + journaux du substrat |

> *« La parade est l'architecture, pas le contrat. »*

---
## Le contenu externe

Le pilote lit du texte qu'il n'a pas écrit : issues, revues, journaux de CI, alertes, pages web. Sur un dépôt public, n'importe qui y écrit. C'est l'**injection de prompt indirecte**.

> **Ce qui a des droits ne lit pas de texte libre ; ce qui lit du texte libre n'a aucun droit.**

| Étape | Qui | Droits |
|---|---|---|
| 1. Collecter | un script déterministe | lecture seule |
| 2. Analyser | un modèle | **aucun** : ni outil, ni jeton, ni réseau |
| 3. Agir | l'humain, ou un agent outillé | ceux de l'action, sur la **proposition** et les preuves brutes |

---
## Ce qui compte comme texte libre

- Tout ce que le superviseur n'a pas écrit lui-même.
- Le corps d'une story qu'il a rédigée est une **consigne** ; un commentaire de tiers sur la même issue est une **donnée**.
- L'absence de droits de l'étape d'analyse relève de l'**anneau 3** : un `deny` d'anneau 1 se contourne par délégation.

**Limite assumée** : en développement interactif, la séparation complète n'est pas tenable. Ce qui reste vrai : un texte externe est une donnée, toute action qu'il suggère au-delà d'un correctif local repasse par l'humain, et les irréversibles restent en anneau 3.
