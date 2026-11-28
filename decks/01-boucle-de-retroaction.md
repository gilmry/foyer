---
titre: La boucle de rétroaction, primitive de tout le cadre
resume: Le cercle en cinq temps dont héritent tous les skills et tous les personas.
sources: Boucle-de-retroaction.md, Methode-Foyer.md
---
# La boucle de rétroaction

La primitive unique de la Méthode Foyer : tout le reste en hérite.

---
## Un cercle en cinq temps

> **Conception → Construction → Résultat → Évaluation → Amélioration → (Conception…)**

- **Conception** : tu poses le critère *avant* de produire (une hypothèse falsifiable d'avance : specs, ADR, plan).
- **Construction** : tu produis.
- **Résultat** : l'artefact existe.
- **Évaluation** : un **outil externe objective** le résultat. Jamais ton seul jugement.
- **Amélioration** : tu révises, et le cercle se referme sur une nouvelle Conception.

---
## En une phrase

*Agir → un outil objective → ça remonte → tu ajustes.*

C'est la vérification rendue mécanique : l'antidote au danger

> « assez fiable pour qu'on cesse de vérifier ».

Le cycle rouge/vert/bleu n'est qu'**une instance** de ce cercle : l'outil qui objective y est une suite de tests écrite à l'avance.

---
## Quand sortir du cercle

- On referme **tant que l'Évaluation réfute** : test rouge, gate qui bloque, infrastructure non convergée.
- On sort **quand elle ne réfute plus**.
- Avant toute sortie sur un choix **irréversible**, **l'humain valide**.

Un cercle ne s'arrête pas seul ; une story, si.

---
## L'unité de travail : le tour de cercle

- Le **tour** est la maille de l'estimation et l'axe relatif du Gantt.
- Une story = *N* tours.
- Les terrains ne diffèrent pas par l'unité, mais par **quel outil objective** et **combien de tours pour converger**.

---
## Ce que coûte un tour : deux axes

| Axe | Ce qu'il mesure | Qui le paie |
|---|---|---|
| **Tokens** | ce que l'agent génère et relit | le modèle |
| **Wall-clock** | la latence de l'outil d'Évaluation (quasi nulle pour un test unitaire, longue pour une convergence d'infrastructure ou un run CI) | le superviseur |

Coût d'une story ≈ *N* tours × (tokens + wall-clock).

Le superviseur est idéalement un **binôme** : le temps en plus est un investissement contre le *bus factor 1*.

---
## La story habilitante

Sans outil pour objectiver, pas d'Évaluation, donc pas de cercle.

**Mettre en place ce qui permet de boucler est donc une story** : harnais de tests, gates qualité et sécurité, observabilité, CI.

- Elle livre *la capacité de boucler*.
- Elle **précède** les stories qui en dépendent.
- Sa forme aboutie : `git clone` + un agent reconstruit les environnements et les postes, sous enforcement.

---
## Le cercle monte : une spirale entre les grains

À grain constant, le cercle **itère** (story après story). Entre les grains, **l'Amélioration d'un grain alimente la Conception du grain au-dessus** :

1. la **fabrication** nourrit le pilotage (amélioration continue) ;
2. le **pilotage** nourrit l'architecture (cycle ADR / ADM de TOGAF) ;
3. l'**architecture** nourrit la méthode elle-même : le *méta-grain*.

Même forme à tous les grains : c'est l'auto-similarité.

---
## Le méta-grain : la méthode comme artefact

La méthode est elle-même évaluée et améliorée, sinon elle devient un texte figé.

Trois signaux ouvrent le méta-cercle :

1. un skill est né d'un **incident réel** que le manifeste ignorait ;
2. un **concept** Foyer manque au manifeste ;
3. une estimation `[caler]` a été **remplacée par du mesuré**.

Tenu par l'**architecte solution**. Sortie : manifeste mis à jour, ou écart justifié par un ADR méthodologique, validé par l'humain.

---
## Deux axes de spécialisation, à ne pas mélanger

| Axe | Question | Ce qui le porte |
|---|---|---|
| **Terrain** | *quel outil objective ?* | les **skills** (cycle-dev, gates, convergence IaC, adoption, fiabilité…) |
| **Rôle / grain** | *qui tient le cercle, à quelle échelle ?* | les **personas** (chef de projet, lead developer, platform engineer…) |

Un persona compose plusieurs skills ; un skill n'a pas de titulaire.

---
## Le point irréversible et le répondre-de

Quand un tour engage un choix **irréversible** (branche → environnement, durcissement serveur, dépendance non rotable, choix du barreau), tu présentes le motif et **l'humain valide**.

> **« Pourrai-je en répondre, et devant qui ? »**

Trois temps, dans cet ordre : **human in the loop** (pendant, pas après), **AI first execution** (l'exécution part de l'agent), **human answerable** (c'est l'humain qui en répond, cela ne se délègue pas).

---
## Les garde-fous qui rendent la primitive fiable

- **L0, contexte propre** : `CLAUDE.md` / `AGENTS.md` ≤ 5k tokens, sans doublon ni bruit.
- **L1, sécurité à l'exécution** : `deny` sur l'irréversible, `ask` sur l'engageant ; détection de secrets ; hooks avant et après chaque outil.
- **L2, discipline de validation** : quatre classes de tests (`@happy` `@negative` `@edge` `@security`), test rouge d'abord, rapport de release signé GO par l'humain.

> Sans ces garde-fous, la méthode reste une intention. Avec, elle devient un système de production reproductible.
