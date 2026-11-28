---
titre: BMAD, concevoir avant de coder
resume: Cinq personas, cinq livrables, de la vision TOGAF au backlog « Agent IA Ready », conditionnés par l'archétype.
sources: bmad/BMAD-Conception.md, bmad/archetypes.md, bmad/personas/05-validateur.md, bmad/livrables/validation.template.md, pilote/roles/conception-bmad.md
---
# BMAD : concevoir avant de coder

Le premier tour du cercle, au grain projet.

---
## Ce que fait BMAD

Il traduit la vision stratégique (TOGAF) en un backlog structuré : par où commencer, dans quel ordre.

**Épopées → capacités → fonctionnalités → user stories**, sans que rien n'entre en sprint sans alignement à la vision.

> **Règle d'or : un agent = un rôle = un livrable.**

Chaque persona génère ; le superviseur valide avant le suivant. Chaque livrable porte une **signature humaine** (date, nom, rôle, version).

---
## Le pipeline

| Phase TOGAF | Persona | Livrable |
|---|---|---|
| A — Vision | Analyste | Product Brief |
| B-C — Métier + SI | Product Manager | PRD |
| C-D — SI + Technique | Architecte | Architecture (7 couches, ADR), plan de gestion des vulnérabilités |
| E — Solutions | Scrum Master | Épopées et stories |
| F — Migration | Validateur | Rapport de validation |

Un persona à la fois dans le contexte de l'agent : une conversation = un rôle.

---
## Étape 0 : la configuration du projet

Le superviseur fixe ce que chaque persona reçoit :

- le **nom** et le **domaine métier** ;
- la **stack** : backend hexagonal (DDD au centre), frontend Astro statique et îlots Svelte ;
- les **contraintes** : RGPD, ISO 27001, NIS2, souveraineté, multilingue ;
- l'**échelle** visée : Scrum, Nexus ou SAFe (réévaluable au Gantt) ;
- l'**archétype** du composant.

---
## L'archétype : deux facettes combinables

| Facette | Pôle 1 | Pôle 2 |
|---|---|---|
| **État** | **stateless** : aucun état persisté (transformation, passerelle, fonction pure) | **stateful** : un état persisté |
| **Surface** | **API-first** : le contrat est le produit | **full-stack** : front et back, les sept couches |

L'archétype fixe les couches en scope, les sections de chaque livrable et les gates conditionnels.

---
## Ce que l'archétype met en scope

| Section | stateless | stateful | API-first | full-stack |
|---|---|---|---|---|
| Invariants métier du domaine | ○ | ✓ | ○ | ✓ |
| Modèle de données, migrations | — | ✓ | ○ | ✓ |
| Idempotence / pureté | ✓ | ○ | ○ | ○ |
| Contrat API **matérialisé** | ○ | ○ | ✓ | ✓ |
| Frontend (îlots, pages) | — | — | — | ✓ |
| E2E + preuve de valeur | ○ | ○ | contract tests | ✓ |

✓ requis · ○ si la facette état l'impose · — hors scope

---
## Le validateur : PASS, CONCERNS ou FAIL

Il vérifie la cohérence DDD, la traçabilité Brief → PRD → Architecture → Stories, l'hexagonal, la **matrice 4×N** (`@happy` `@negative` `@edge` `@security` pour chaque exigence), le contrat matérialisé, les flux de données…

**Score de fidélité, ≥ 80 pour PASS** :

- 25 pts : capacités du Brief → exigences du PRD
- 25 pts : exigences → couches d'architecture
- 25 pts : exigences → stories
- 25 pts : les quatre classes de tests couvertes

---
## « Agent IA Ready »

Une story n'entre en fabrication que si :

- ses specs sont **assez précises pour qu'un agent boucle sans deviner** ;
- ses critères d'acceptation sont **testables** ;
- ses **points irréversibles** sont identifiés et marqués « validation humaine ».

Sauter cette validation est l'erreur que le rôle `conception-bmad` interdit.

---
## La condition de sortie

BMAD est un cercle : on reboucle vers le persona concerné **tant que le validateur réfute**.

On sort **au verdict PASS**, et ce passage est une décision engageante : **le superviseur valide**.

La sortie déclenche le **pilotage** : le chef de projet en tire WBS, Gantt et coût ; la roadmap par capacité est sa matière.
