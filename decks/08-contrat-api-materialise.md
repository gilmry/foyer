---
titre: Le contrat d'API matérialisé
resume: Un contrat décrit n'est pas un contrat matérialisé ; quatre éléments rendent la dérive entre front et back impossible à ignorer.
sources: skills/contrat-api.md, bmad/archetypes.md
---
# Le contrat d'API matérialisé

Prévenir la dérive entre le frontend et le backend.

---
## Le piège

L'archétype full-stack coche « Contrat API (OpenAPI) ».

On lit ce ✓ comme « il existe une section qui décrit les conventions REST », et on considère la case remplie.

**Un contrat décrit n'est pas un contrat matérialisé.** Sans mécanisme qui rend la dérive impossible à ignorer, le contrat se délite route par route, silencieusement, jusqu'à casser un flux critique en production.

---
## Un incident réel (juillet 2026)

Un premier passage BMAD avait rempli le contrat en prose et conclu à un MVP « 85 % livré ». Un test E2E piloté par agent a rendu **NO-GO** :

- **145 routes backend, 0 annotée** : aucun schéma généré ;
- un client frontend de **2 134 lignes écrit à la main**, plus 27 appels `fetch` non typés ;
- une dérive de casse sur un même flux (`PascalCase` contre `snake_case`) ;
- un même champ lu `base_price` et écrit `price` ;
- un identifiant porté tantôt par l'URL, tantôt par le corps : la cause directe d'une erreur 500 systématique.

Aucun de ces signaux n'était visible en lisant la section du PRD.

---
## Les quatre éléments, non optionnels

| # | Élément | Ce qu'il empêche |
|---|---|---|
| 1 | **Annotation exhaustive à la source** : la spec se génère depuis le code | d'oublier d'annoter |
| 2 | **Client frontend généré**, jamais écrit à la main | la double maintenance |
| 3 | **Désérialisation stricte** (`deny_unknown_fields`) | la dérive silencieuse, qui devient un échec bruyant |
| 4 | **Tests de contrat en CI** : spec synchronisée, routes existantes | la régression qui passe jusqu'à la fusion |

Les quatre ensemble, dès le sprint 0 : pas « si le temps le permet ».

---
## Pourquoi pas un sous-ensemble

- « Seulement les routes critiques » : la dérive migre vers les routes non annotées.
- Un fichier écrit à la main qui coexiste avec le client généré recrée la double maintenance : la bascule est totale, ou strictement bornée avec une date de fin.
- Le test de contrat vit **en CI** (anneau 3), pas seulement dans la boucle de l'agent.

---
## Où ça se rattache dans BMAD

- **Product Manager** : le PRD nomme le mécanisme concret (outil d'annotation, fichier généré, outil de génération), pas des conventions.
- **Architecte** : un **ADR de matérialisation du contrat** avant la première phase de code.
- **Scrum Master** : le harnais de contrat est une sous-story **non optionnelle** de la story habilitante.
- **Validateur** : « contrat matérialisé, pas seulement décrit » au barème de fidélité.

---
## D1, et seulement D1

Ce skill couvre la **dimension contrat (D1)** : un frontend découplé, sans `fetch` ni URL en dur.

La **dimension rendu (D2)**, îlots Astro + Svelte, est une décision à part : tranchée par la règle de sobriété en rétrofit, posée par défaut sur un nouveau projet.

D1 sans D2 tranchée = un front qui consomme le contrat, mais dont l'apparence n'est ni prouvée ni engagée.

---
## Selon la taille et la stack

- **Petit projet** : ne pas sauter les quatre éléments. Réduire le formalisme de l'ADR, jamais le mécanisme : le coût de la dérive est invisible jusqu'au NO-GO.
- **API-first sans frontend propre** : tout s'applique, moins le client généré.
- **Stack sans annotation** : en transitoire, miroiter les gates (spec maintenue à la main, contrat plus faible) ; la destination reste la stack du kit, et le résidu reste visible au diagnostic jusqu'à extinction.
