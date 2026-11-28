---
titre: Le bootstrap, tout reconstruire depuis un clone
resume: La story habilitante aboutie : un clone neuf et une commande reconstruisent tout ; puis les sept gestes d'un nouveau projet avec le kit.
sources: skills/bootstrap-delivrabilite.md, skills/bootstrap-nouveau-projet.md, Boucle-de-retroaction.md
---
# Le bootstrap

Rendre tout reproductible depuis un clone, avant la première story métier.

---
## La cible

> Un `git clone` neuf + **une commande d'agent** reconstruisent l'intégralité : les environnements, les postes, l'enforcement. **Idempotent** : relancer donne le même état.

- Sans elle, pas de capacité de boucler : elle **précède** toute story métier.
- C'est du **répondre-de** : on ne répond que d'un environnement qu'on sait reconstruire. Un environnement non reproductible est une dépendance subie, non assumée.

---
## Six couches, toutes déclarées dans le dépôt

1. **Versions d'outils** figées (`.tool-versions`, `mise`, Nix) : fin du « ça marche chez moi ».
2. **Poste superviseur** : devcontainer, `docker-compose`, une commande qui monte la stack.
3. **Les quatre environnements** : dev, intégration, staging, production ; mapping branche → environnement déclaré.
4. **L'enforcement substrat** : hooks, CI, protection de branche, bac à sable.
5. **La config agent** : `AGENTS.md`, permissions.
6. **Les références de secrets** : le bootstrap câble les **références**, jamais les secrets.

---
## Pourquoi un kit plutôt qu'un guide

Un guide laisse l'agent **décider** de la conformité à chaque choix.

Un kit la **pré-décide** : les couches existent, les gates sont câblés, le contrat est matérialisé. L'agent **étend**, il ne bâtit pas.

> C'est la différence entre une recette et un moule : le moule a déjà la forme, il reste à y verser le domaine métier.

---
## Les sept gestes d'un nouveau projet (1/2)

1. **Déclarer l'archétype**, et le consigner : il conditionne tout.
2. **Poser la toolchain reproductible** : image de travail, commande unique, environnements, enforcement. Sortie : clone neuf + commande → l'application démarre et les gates passent.
3. **Vérifier que le harnais est vivant** : rejouer la boucle complète, puis une **preuve de sensibilité** (un drift artificiel doit faire passer le gate au rouge).
4. **Remplacer le domaine d'exemple** par le premier domaine métier : rouge, vert, bleu ; l'exemple est **retiré**.

---
## Les sept gestes d'un nouveau projet (2/2)

5. **(full-stack)** Monter le frontend **îlots-first**, qui ne parle à l'API qu'à travers le **client généré** ; poser le parcours de référence et ses deux harnais (E2E + preuve de valeur).
6. **Écrire l'`AGENTS.md` du projet** : architecture et sa loi, commandes, gates, règles de l'agent. Si le prochain agent a besoin qu'on lui réexplique, il est mal écrit.
7. **Les irréversibles** (production, protection de branche, datastore, première migration) : l'agent présente l'état, **l'humain valide**.

---
## Les pièges connus

| Tentation | Antidote |
|---|---|
| « Le harnais, quand l'app marchera » | il **précède** la première story ; sans outil, pas de cercle |
| « Le contrat est décrit dans le README » | décrit n'est pas matérialisé |
| « La couche BDD est redondante » | elle porte le cas d'usage en langage métier |
| « SQLite local prouve la portabilité » | il ne prouve que SQLite ; la CI joue la vraie base |
| « Le gate est vert, donc il marche » | un gate jamais vu rouge n'a pas prouvé qu'il bloque |

---
## Definition of Done

- Clone neuf + une commande → l'application démarre, **sans diff à la relance**.
- Gates verts en local et en CI, **chacun vu rouge au moins une fois**.
- Premier domaine métier, quatre classes de tests dans les quatre couches.
- Exemple retiré, `AGENTS.md` écrit, protection de branche active.
- Les irréversibles validés par l'humain.
- *(full-stack)* le parcours rejoué par les deux harnais, invariant anti-dette en place.

Même pour un tout petit projet : on réduit le **formalisme**, jamais le **mécanisme**.
