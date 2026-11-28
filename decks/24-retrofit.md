---
titre: Le rétrofit, un strangler et pas un big-bang
resume: Mesurer la dérive, poser le harnais avant le métier, extraire couche par couche, verrouiller, puis prouver la convergence en re-mesurant.
sources: skills/migration-projet-existant.md, pilote/journeys/retrofit.md, pilote/arbitrage.md
---
# Le rétrofit

Amener un projet existant non conforme vers le kit, **un périmètre à la fois**.

---
## Le principe : le strangler

- On ne réécrit pas l'application en une fois : on l'**étrangle** autour du harnais, un périmètre à la fois.
- L'ancien code reste en place **tant que le nouveau n'est pas prouvé**.
- Legacy et nouveau **coexistent** jusqu'à la preuve d'équivalence, puis le legacy est supprimé.
- Le harnais se pose **avant** de toucher au métier, pour que la dérive ne se reforme pas pendant la migration elle-même.

---
## Phase 0 : le diagnostic de dérive

On **mesure** l'écart, et on le **consigne** en ADR (l'état initial). Aucune extraction.

| Dimension | Signal de dérive |
|---|---|
| **Architecture** | framework ou ORM dans la couche métier |
| **Contrat API** | client à la main, `fetch` non typés, pas de spec |
| **Frontend D1** (contrat) | URL en dur, aucun parcours partagé |
| **Frontend D2** (rendu) | rendu côté serveur, SPA monolithique, code mort |
| **Persistance** | SQL inline, `ALTER` à la main, pas de `down.sql` |
| **Tests** | absents, ou E2E seuls |
| **Secrets** | en clair dans le dépôt |

---
## Phase 1 : le harnais avant le métier

1. **Environnement reproductible**.
2. **Gates plancher** (secrets, migrations réversibles).
3. **Suite de caractérisation** : elle fige le comportement actuel, **bugs compris et documentés**.

**Gate bloquant** : plancher et caractérisation verts avant toute extraction.

Urgence opérationnelle ? Le harnais se pose **même en premier** : c'est lui qui rendra l'incident répondable.

---
## Phase 2 : couche par couche

Pour chaque périmètre, rouge/vert/bleu, **dans cet ordre** :

| Étape | Sortie |
|---|---|
| 2.1 Domaine pur | tests unitaires verts, domaine sans framework |
| 2.2 Cas d'usage | tests BDD verts, en langage métier |
| 2.3 Adaptateurs | intégration et **caractérisation** vertes |
| 2.4 Contrat API | spec, client généré, désérialisation stricte |
| 2.5 Frontend D1 | client généré, parcours de référence, E2E, doc vivante |
| 2.6 Frontend D2 *(conditionnel)* | îlots d'abord, **régression visuelle** verte |

Un périmètre est migré quand les quatre couches sont vertes, le contrat vert, et la caractérisation prouve le comportement externe inchangé.

---
## La règle de sobriété : D1 toujours, D2 sur mesure

- **D1 (contrat)** : toujours obligatoire. Aucun ADR n'en dispense.
- **D2 (rendu)** : déclenchée par la **dérive mesurée**. On ne migre pas le rendu « pour la propreté ».
- Sans dérive de rendu, le report est **consigné en ADR** et reste visible au diagnostic jusqu'à extinction. Jamais un abandon.

---
## Phases 3 et 4 : verrouiller, puis prouver

- **Verrouillage** : gates plancher bloquants en CI, protection de branche, `AGENTS.md` qui engage l'architecture.
- **Convergence** : on **re-mesure** le diagnostic de la phase 0 ; on vise le vert sur les sept dimensions.

> Fin = **convergence prouvée**, pas « ça tourne ». « Ça tourne » était déjà vrai avant.

---
## Les bascules, validées par l'humain

| # | Bascule | Preuve |
|---|---|---|
| 0 | **Stack** : le périmètre passe sur la stack du kit | tests quatre couches, caractérisation, recette |
| 1 | **Backend** : SQL inline retiré, front sur le client généré | tests quatre couches, caractérisation |
| 2 | **Frontend** : écrans en îlots, ancien rendu supprimé | E2E **et** régression visuelle |
| 3 | **Suppression d'un périmètre legacy** | tests quatre couches, caractérisation, trafic basculé |
| 4 | **Suppression ou reversion d'une migration en production** | analyse d'impact sur les données |
| 5 | **Architecture engagée** | diagnostic re-mesuré, tout vert |

La destination est fixée ; on arbitre **quand et comment**, jamais *si*.

---
## Les pièges, et leur antidote

- « On réécrit tout d'un coup » : le big-bang est le seul scénario où le projet **ne marche plus** pendant la migration.
- « Les tests après » : sans caractérisation, on ne prouve rien.
- « On garde le legacy en commentaire » : **git est l'archive**.
- « L'E2E est vert, l'écran est migré » : l'E2E prouve que **ça marche**, pas que **ça ressemble**.
- « Je recopie le golden sur le nouveau rendu » : les goldens sont **dérivés de l'ancien rendu**.

---
## Le point d'entrée : un prototype

Un prototype sorti de l'atelier se rétrofite aussi, avec deux différences :

- **L'arrivée est le kit de sa stack** : un prototype FastAPI rejoint le kit FastAPI.
- **On dispose de l'intention** : le journal `docs/intentions.md` range chaque comportement capturé en **règle voulue** (gardée, avec son test) ou **comportement accidentel** (corrigé, en le nommant).

Ce qui ne migre jamais : **les données de production**. Le rétrofit migre le code.
