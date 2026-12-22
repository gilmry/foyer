# Skill — Cycle dev (rouge / vert / bleu)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`. C'est **l'instance canonique du cercle** : l'outil qui objective est une suite de tests écrite à l'avance. Lit l'archétype déclaré (`../bmad/archetypes.md`).*

---

## La séquence — une story = un tour de cercle, en six temps

| Temps | Qui | Ce qui en sort |
|---|---|---|
| 1. 🔴 **Rouge** | l'agent qui code | les tests, tous en échec |
| 2. **Gardiens** | architecte sécurité, testing engineer | le critère est complet, ou retour au rouge |
| 3. 🟢 **Vert** | l'agent qui code | le minimum de code, suite verte |
| 4. 🔵 **Bleu** | l'agent qui code | refactor, gates, E2E |
| 5. **Gardiens** | AppSec, testing engineer | les tests prouvent quelque chose |
| 6. **Pentester** *(produit exposé)* | [pentester](../personas/pentester.md) | la story attaquée sur une cible jetable, ses failles renvoyées au rouge |

La story finie est une **brique**. Quand l'**intégration** rassemble toutes les briques, le [chasseur de failles](../personas/chasseur-de-failles.md) attaque l'ensemble (§ À l'intégration).

### 🔴 ROUGE — *Conception : poser le critère avant de produire*

Tu écris les tests **avant** le code, dans cet ordre :

1. **BDD** (comportement, lisible métier) — scénarios Gherkin
2. **TDD** (unitaire, contrat technique)

Chacun couvre **quatre classes**, sans en sauter :

- `@happy` — le chemin nominal
- `@negative` — les entrées invalides et les échecs attendus, gérés proprement
- `@edge` — les bornes (vide, max, concurrence…)
- `@security` — abus, injection, autorisation

**Tous les tests échouent.** Le rouge prouve que le critère est falsifiable et actuellement non satisfait (hypothèse posée, au sens Popper).

### 🟢 VERT — *Construction : produire jusqu'à l'objectivation*

Tu écris le **minimum de code** pour faire passer toute la suite au vert. Rien de spéculatif (YAGNI). La suite verte est la **première Évaluation** : le résultat est objectivé par un outil externe, pas par ton jugement.

### 🔵 BLEU — *Amélioration + Évaluation lourde, puis sortie*

1. **Refactor** sous la protection de la suite verte (lisibilité, SOLID, DRY).
2. **Quality gate** (code) → voir `gates.md`.
3. **Compléter** avec **E2E + tests d'intégration**. Pour le full-stack : le
   **parcours de référence** (`journeys/`) est posé **ici, au fil de l'eau** —
   le **gate E2E** (rapide, bloquant) et la **preuve de valeur** (même
   parcours rejoué en cadence 1 action/1s, galerie + vidéo, rapport non
   bloquant) → `documentation-vivante.md`.
4. **Security gate** (code + e2e) → voir `gates.md`.
5. **Commit.** Hooks locaux (DRY avec la CI) ; **au plus tard en pre-push : CI complète**.

## Les gardiens de tags — deux revues, un backlog commun

L'agent qui écrit les tests puis le code ne juge pas seul ses propres tests : sinon le cercle s'auto-valide, et une suite verte ne prouve plus rien. Chaque classe a un **gardien**, qui la relit à deux moments.

| Classe | Gardien | Ce qu'il vérifie |
|---|---|---|
| `@happy` | le chef produit (PO) | le scénario décrit le besoin réel, dans la langue du domaine |
| `@negative` · `@edge` | [testing engineer](../personas/testing-engineer.md) | chaque règle du domaine a son cas invalide et sa borne ; en *API-first*, les contract tests |
| `@security` | [architecte sécurité](../personas/architecte-securite.md) à la conception, [AppSec](../personas/appsec.md) au bleu | les scénarios couvrent les menaces du modèle ; les tests prouvent chaque exigence `SEC-xxx` |

1. **Fin du rouge, avant le vert** — chaque gardien relit les scénarios de sa classe. Une classe faible (règle sans négatif, menace sans scénario) renvoie au rouge : **on ne passe pas au vert** sur un critère incomplet.
2. **Au bleu** — chaque gardien vérifie que les tests de sa classe **prouvent** quelque chose : pas d'assertion vide, pas de test qui passe à tous les coups. Un test qui reste vert quand on casse volontairement le code n'objective rien : le gardien le prouve par un **mutant déclaré** (ci-dessous), pas à la main.

**Mutants déclarés** ([ADR](ADR-mutants-declares.md)). Le catalogue `tests/mutants/catalogue.toml` du projet garde, pour chaque exigence `SEC-xxx` et chaque règle suivie, de un à cinq mutants qui la cassent de la façon dont elle est écrite, avec les fichiers de test qui doivent les tuer. Le gate `mutants` les rejoue sur une copie à chaque CI. Au bleu, le gardien qui doute d'un test **ajoute un mutant** au lieu d'ouvrir une story : tué, la preuve est acquise et rejouée ; survivant, il est déclaré `attendu = "survivant"` avec la story qui le suit, et c'est **seulement** dans ce cas qu'une story naît. Une story de fabrication ne fait que ré-ancrer un mutant quand le code bouge ; en supprimer un, ou changer ce qu'il casse, passe par le gardien. Une exigence `SEC-xxx` est tenue quand un test la cite et qu'un de ses mutants est tué.

**Le backlog commun.** Toute trouvaille, d'où qu'elle vienne, devient une story portant sa classe : gardien, [pentester](../personas/pentester.md) au sixième temps de chaque story, [chasseur de failles](../personas/chasseur-de-failles.md) à l'intégration, [testeur exploratoire](../personas/testeur-exploratoire.md), support, [mainteneur sécurité](../personas/mainteneur-securite.md) en production. Elle rouvre un rouge. C'est la boucle vertueuse : **une faille ou un bug trouvé une fois devient un test, et ne peut plus revenir.**

*Dans le pilote.* Le rôle `gardien-de-tags` (`pilote/roles/gardien-de-tags.md`) rend ces deux revues exécutables : un appel par classe et par moment, sous le persona du gardien.

*Coût.* Les deux revues ajoutent du wall-clock. Seul, un gardien est un agent distinct, à contexte frais, qui n'a pas écrit les tests qu'il relit ; l'humain garde `@happy` et tranche sur `@security`.

## Le pentester — sixième temps de la story

Sur un produit **exposé**, une story passée au bleu et relue par ses gardiens n'est pas encore finie : le [pentester](../personas/pentester.md) l'attaque, avec [`test-intrusion-web.md`](test-intrusion-web.md), sur la cible jetable du harnais. Il se borne à **ce que la story ajoute ou change**, et connaît son contrat et ses menaces. Une faille confirmée renvoie la story **au rouge**, par un test `@security` qui la reproduit. Une story qui ne touche aucune surface exposée (un calcul interne, un libellé) l'écrit en une ligne : « pentester : sans objet », avec la raison.

C'est une **revue**, pas un gate bloquant de la CI : un agent qui explore ne rend pas deux fois le même verdict (`gates.md`).

## À l'intégration — le chasseur de failles

Des briques sûres une à une ne font pas un ensemble sûr. Quand l'intégration rassemble **toutes les briques du backend**, et avant toute mise en production, le [chasseur de failles](../personas/chasseur-de-failles.md) cherche à l'aveugle ce qui passe entre elles, dans une **fausse production éphémère**, jamais la vraie : [`chasse-aux-failles.md`](chasse-aux-failles.md). Ce qu'il trouve rouvre un rouge, comme le reste.

## Et la non-régression ?

Il n'y a pas de famille de tests « de non-régression » : **la suite entière est la non-régression**, à trois conditions. Elle est **rejouée en entier** à chaque modification (`harness/ci.sh`). Un test ne change pas en même temps que le code **sans relecture** : c'est la raison d'être des gardiens, et plus encore quand un agent écrit les deux. Les tests **vérifient vraiment** : le test de mutation le mesure. S'y ajoutent deux tests spécifiques : celui qui reproduit un bug avant sa correction, et la caractérisation du code existant (`migration-projet-existant.md`).

## Tracer `SEC-xxx` jusqu'au test

Une exigence de sécurité qui ne se retrouve dans aucun test est un souhait. Le modèle de menaces de l'Architecture (`../bmad/livrables/architecture.template.md`) numérote ses exigences `SEC-xxx` ; le cycle les suit jusqu'au code, par l'identifiant.

1. **Au rouge** — la story nomme les `SEC-xxx` qu'elle touche. Chaque scénario ou test `@security` **cite l'identifiant qu'il prouve** : en tag (`@SEC-012`), dans le nom ou dans le commentaire du test, selon l'usage de la pile. Un test `@security` sans identifiant ne prouve aucune exigence connue : soit l'exigence manque au modèle de menaces et on l'y ajoute d'abord, soit le test est mal classé.
2. **Au vert** — le gate `trace-sec` rejoue le lien, sans jugement humain : `python3 harness/trace_sec.py --exigences <architecture> --tests <dossiers> --exige <SEC de la story>`. Rouge si une exigence de la story n'a aucun test, ou si un test cite une exigence qui n'existe pas (identifiant inventé, exigence retirée). Le script est fourni par Foyer (`../tools/gates/trace_sec.py`) ; le projet le copie dans son `harness/`, comme le reste de ses gates.
3. **Au bleu** — le gardien `@security` (AppSec) part de la matrice produite par le gate, exigence → fichier et ligne, et vérifie ce que le gate ne voit pas : que le test **rougit** quand on viole l'exigence. La colonne « Vérifiée par » du modèle de menaces est mise à jour dans le même commit.
4. **Avant promotion** — `--complet` : toute exigence déclarée a un test, ou une ligne motivée dans le fichier `--hors-test` (revue AppSec, pentest, risque accepté par un ADR daté). Une ligne sans raison écrite ne dispense de rien.

*Deux séries.* Un kit qui porte son propre modèle de menaces numérote ses exigences `SEC-Kxx` ; le projet garde `SEC-xxx`. Le gate lit les deux fichiers, et les deux séries ne se croisent pas.

*Limite.* Le gate prouve qu'un renvoi existe, pas que le test vaut quelque chose : une citation dans un test vide passe. C'est pourquoi il s'ajoute au gardien et ne le remplace pas. Les identifiants de fonctionnalité (`FR-xxx`, story) se citent de la même façon dans le code et les tests, par usage ; seul `SEC-xxx` est tenu par un gate, parce qu'une menace oubliée ne se voit pas à l'écran.

## Conditionnement par archétype

Tu adaptes `@edge`, le harnais et le `@security` selon l'archétype :

- **stateless** — `@edge` = property-based sur les entrées ; **pas de harnais DB** ; tests d'**idempotence/pureté**.
- **stateful** — `@edge` = concurrence et transitions d'état ; **intégration DB** en phase bleue.
- **API-first** — BDD **au niveau contrat** ; **contract tests** ; `@security` = abus de contrat, autorisation, versioning.
- **full-stack** — **E2E cross-stack** en bleu (gate) **+ la preuve de valeur** : le parcours de référence rejoué en cadence 1 action/1s (galerie + vidéo, rapport non bloquant) **+ la régression visuelle** (goldens du même parcours, bloquante si une bascule de rendu D2 îlots-first est engagée — `migration-projet-existant.md`) — voir `documentation-vivante.md` ; `@security` inclut CSP/XSS sur les îlots Svelte.

## La condition de sortie

On reboucle **tant qu'un test ou une gate réfute** (rouge, gate bloquée, e2e en échec). On sort **quand tout est vert, que les gates passent et que le pentester a rendu son avis** (ou qu'il est sans objet). Le **push vers une branche GitFlow source de vérité du déploiement** est un point **irréversible** : tu présentes l'état (suite + gates + CI), **l'humain valide**.

## Coût du tour (rappel primitif)

- **Tokens** — génération des tests puis du code → coût modèle.
- **Wall-clock** — quasi nul pour l'unitaire/BDD ; plus élevé pour E2E et run CI → coût superviseur.

Le tour se tient idéalement **en binôme** (rouge à deux pour poser le critère, revue du bleu à deux) : transmissibilité et anti-*bus factor 1*, au prix d'un wall-clock assumé — un investissement, pas un surcoût (cf. Manifeste, conviction 8).

Le nombre de tours d'une story est estimé au **point 0** (Brief/Stories) et resserré story après story par le **CSI**.

---

*Registre guidance ; les gates et hooks (enforcement déterministe) sont le filet. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
