---
titre: Les trois axes du cadre, et le flux de bout en bout
resume: Qui est l'agent, quel outil objective, qui tient le cercle ; puis le chemin de l'idée à la production.
sources: README.md, Boucle-de-retroaction.md, Gouvernance-emboitee.md, CLAUDE.md
---
# Les trois axes du cadre

Comment se lit Foyer, et dans quel ordre il s'enchaîne.

---
## Ce que Foyer sépare

Trois choses que rien n'oblige à savoir assembler soi-même :

| Pièce | Ce que c'est |
|---|---|
| **Un cadre-harnais** | le *pilote* et les *gates* : des commandes à code de sortie qui objectivent le résultat |
| **Un modèle** | l'agent : Claude Code, ChatGPT, Qwen, OpenCode… peu importe |
| **Un kit** | un squelette d'application exécutable, en architecture hexagonale, prêt à piloter |

---
## Trois axes, trois familles de fichiers

| Axe | Question | Fichiers |
|---|---|---|
| **Valeurs** | qui est l'agent ? | `Manifeste-Foyer.md` |
| **Terrain** | quel outil objective ? | `skills/` |
| **Rôle / grain** | qui tient le cercle, à quel grain ? | `personas/` et `bmad/personas/` |

Tous héritent d'**une seule primitive** : la boucle de rétroaction (`Boucle-de-retroaction.md`).

---
## Les skills : le pourquoi de chaque outil

- **Les quatre outils d'objectivation**, enfants directs de la primitive : `cycle-dev` (tests), `gates` (analyseurs), `convergence-iac` (état observé), `adoption` (usage réel).
- **L'exploitation** : fiabilité SRE, correctif de sécurité, support à trois lignes, déploiement progressif.
- **Le cycle de vie** : export des données, décommissionnement.
- **La décision** : arbitrage hybride, abaque coût-capacité, conformité, enforcement.
- **Le chemin** : bootstrap, rétrofit, contrat d'API, documentation vivante, hébergement infogéré, atelier de prototypage.

`tools/gates/` porte le **comment exécutable** : des gabarits de CI par stack, à réinstancier dans le projet.

---
## Le flux de bout en bout

1. **Conception** : `bmad/`, pipeline TOGAF A à F jusqu'au backlog « Agent IA Ready ».
2. **Pilotage** : WBS, Gantt, coût, choix du barreau (chef de projet).
3. **Fabrication** : `cycle-dev` + `gates`, couche par couche.
4. **Production** : `convergence-iac`, ou l'hébergement infogéré.
5. **Pilotage continu** : `adoption`, fiabilité, support.
6. **Fin de vie** : restituer, archiver, détruire.

---
## Le pilote : la méthode rendue exécutable

`pilote/` ne réinvente rien : il **séquence** skills, personas et BMAD en parcours qu'un agent peut suivre.

- Point d'entrée : `pilote/BOOTSTRAP.md` (dans Claude Code : `/foyer`).
- Une question Q0 choisit la **porte** : nouveau projet, rétrofit, release, exploitation, export, décommissionnement.
- Un **registre d'état** commité, partagé entre le développeur et le PO, quel que soit leur outil.

Les decks suivants détaillent chaque étape.

---
## Agnostique, par construction

- **De l'agent** : le comportement est écrit en Markdown (`AGENTS.md`, `CLAUDE.md`, `opencode.json`) ; dev et PO peuvent travailler sur des modèles différents, sur le même registre.
- **De la stack** : les kits partagent la même loi hexagonale ; seuls changent les adaptateurs (HTTP, persistance).
- **De l'outillage** : un gate est une commande à code de sortie, identique en local et en CI.

---
## L'idée en une phrase

> Tout travail tourne sur un **même cycle** (Conception → Construction → Résultat → Évaluation → Amélioration), où un **outil externe objective** le résultat, et où l'humain garde la responsabilité : *« pourrai-je en répondre, et devant qui ? »*
