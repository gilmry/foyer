---
titre: Industrialiser la fabrication par agents
resume: Un module, un agent, une machine louée, un relecteur différent ; ce que cela coûte, ce que cela rapporte, et pourquoi l'architecture modulaire en fixe la limite.
sources: skills/industrialisation-agents.md, personas/chef-de-fabrication.md, skills/abaque-cout-capacite.md
---
# Industrialiser la fabrication par agents

Un petit portable **pilote**. Des machines louées à l'heure **travaillent**.

Un module, un agent, une machine, une preuve relue.

---
## Pourquoi : un petit poste

- 4 cœurs physiques, 8 Go de mémoire : **un seul projet** l'occupait en compilant
- Un verrou a mis les projets en file : le poste respirait, le travail attendait
- Ajouter un agent n'ajoutait qu'**un agent qui attend**

Le goulot n'était pas l'intelligence, c'était l'établi.

---
## Le principe

| Un | Pourquoi |
|---|---|
| **module** | un contrat écrit dit où l'agent s'arrête |
| **agent** | un objectif, un brief, un rapport |
| **copie de travail** | jamais deux agents dans le même fichier |
| **machine louée** | ses calculs et ses pannes n'appartiennent qu'à lui |
| **relecteur différent** | personne ne se donne son propre vert |

---
## La séquence

1. Écrire le contrat, puis découper
2. Louer par une recette, briefer, fabriquer
3. Faire relire, réunir les branches une par une
4. Rendre la machine, compter

---
## Ce que cela a coûté

| Mesure, 29 décembre 2026 | Valeur |
|---|---|
| Machines, adresses comprises, du 1er au 29 décembre | **5,41 €** HT |
| Jetons sur trois jours, au tarif public | **environ 630 $** |

La machine est presque gratuite, l'intelligence ne l'est pas. Faire attendre un agent pour économiser une machine est un mauvais calcul.

---
## Ce que cela a rapporté

- **68 heures** de travail d'agents en **15 heures** : 4 à 5 agents à la fois
- **109 essais**, dont 38 rouges, à quelques centimes la machine
- **26 essais** passés du rouge au vert avant toute production

Pas de facteur d'accélération annoncé : personne n'a refait le travail à la file.

---
## Jusqu'où cela monte

La frontière d'un module isole le code **et** le travail.

On ajoute autant d'agents que l'on a de **modules aux frontières nettes**.

Ce qui ne se multiplie pas : écrire les contrats, décider, relire, réunir.
