---
titre: Le cycle dev, rouge, vert, bleu
resume: L'instance canonique du cercle : une suite de tests écrite avant le code, quatre classes, des gardiens.
sources: skills/cycle-dev.md, skills/documentation-vivante.md
---
# Le cycle dev : rouge, vert, bleu

Une story = un tour de cercle. L'outil qui objective : des tests **écrits avant**.

Six temps : **rouge, gardiens, vert, bleu, gardiens, pentester** *(produit exposé)*. Puis, à l'intégration de toutes les briques, le **chasseur de failles**.

---
## 🔴 Rouge : poser le critère

Les tests d'abord, dans cet ordre :

1. **BDD** : le comportement, lisible par le métier (scénarios Gherkin) ;
2. **TDD** : le contrat technique, unitaire.

**Tous les tests échouent.** Le rouge prouve que le critère est falsifiable et pas encore satisfait : une hypothèse posée, au sens de Popper.

---
## Quatre classes, sans en sauter

| Tag | Ce qu'il couvre |
|---|---|
| `@happy` | le chemin nominal |
| `@negative` | les entrées invalides et les échecs attendus, gérés proprement |
| `@edge` | les bornes : vide, maximum, concurrence… |
| `@security` | abus, injection, autorisation |

Une story sans ses quatre classes n'est pas prête.

---
## 🟢 Vert : produire jusqu'à l'objectivation

- Le **minimum de code** qui fait passer toute la suite au vert.
- Rien de spéculatif (YAGNI).
- La suite verte est la **première Évaluation** : le résultat est objectivé par un outil, pas par le jugement de l'agent.

---
## 🔵 Bleu : améliorer, évaluer lourd, sortir

1. **Refactor** sous la protection de la suite verte.
2. **Quality gate** sur le code.
3. **E2E et intégration** ; en full-stack, le **parcours de référence** est posé ici, au fil de l'eau.
4. **Security gate** (code et E2E).
5. **Commit** : hooks locaux, et au plus tard en pre-push, **la CI complète**.

---
## Les gardiens de tags

L'agent qui écrit les tests puis le code ne juge pas seul ses tests : sinon le cercle s'auto-valide.

| Classe | Gardien |
|---|---|
| `@happy` | le chef produit (PO) : le besoin réel, dans la langue du domaine |
| `@negative` · `@edge` | le testing engineer : chaque règle a son cas invalide et sa borne |
| `@security` | l'architecte sécurité à la conception, l'AppSec au bleu |

Deux revues : **avant le vert** (une classe faible renvoie au rouge) et **au bleu** (chaque test prouve-t-il quelque chose ?).

---
## Un test qui ne prouve rien

- Pas d'assertion vide.
- Pas de test qui passe à tous les coups.
- **Un test qui reste vert quand on casse volontairement le code n'objective rien** (*mutation testing*, si outillé).

---
## Le backlog commun

Toute trouvaille devient une story portant sa classe, d'où qu'elle vienne : gardien, pentester au sixième temps, chasseur de failles à l'intégration, testeur exploratoire, support, mainteneur sécurité en production.

Elle rouvre un rouge.

> Une faille ou un bug trouvé une fois devient un test, et ne peut plus revenir.

---
## Selon l'archétype

- **stateless** : `@edge` par propriétés sur les entrées ; pas de harnais de base ; tests d'idempotence.
- **stateful** : `@edge` = concurrence et transitions d'état ; intégration base au bleu.
- **API-first** : BDD au niveau du contrat ; contract tests ; `@security` = abus de contrat, versioning.
- **full-stack** : E2E cross-stack (gate) + **preuve de valeur** (le parcours rejoué à une action par seconde, galerie et vidéo, non bloquant) + **régression visuelle** ; CSP/XSS sur les îlots.

---
## Sortie, et coût du tour

- On reboucle **tant qu'un test ou un gate réfute**. On sort quand tout est vert.
- Le **push vers la branche qui déploie** est irréversible : l'agent présente l'état (suite, gates, CI), **l'humain valide**.
- **Tokens** pour générer tests et code ; **wall-clock** quasi nul en unitaire, plus long en E2E et en CI.
- Idéalement **en binôme** : rouge à deux pour poser le critère, revue du bleu à deux.
- Le nombre de tours s'estime au point 0, puis se resserre story après story.
