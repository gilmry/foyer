---
titre: La convergence IaC, l'état observé
resume: Pour l'infrastructure, l'outil qui objective est l'état observé : appliquer, réappliquer, et l'absence de diff prouve la convergence.
sources: skills/convergence-iac.md, skills/gates.md, skills/depot-cible-sluis.md
---
# La convergence IaC

Ici, l'outil qui objective n'est pas un test écrit d'avance : c'est **l'état observé**.

---
## Le cercle pour l'infrastructure

1. **Conception** : déclarer l'état désiré (états salt idempotents ; pour l'application, la branche GitFlow déclare la cible).
2. **Construction** : appliquer (`salt-ssh`, réconciliateur GitOps).
3. **Résultat** : l'état a changé.
4. **Évaluation** : réappliquer ne produit **aucun diff** ; puis security gate (durcissement, ISO 27001) ; puis tests de déploiement.
5. **Amélioration** : ajuster la déclaration, reboucler jusqu'à stabilité.

---
## Le GitOps est la primitive en continu

- Un réconciliateur compare **en boucle** l'état déclaré à l'état réel.
- Une **alerte** = une divergence qui rentre dans le cercle, et qui appelle le platform engineer.
- Avant le premier cercle, le dépôt cible doit être **admis par Sluis** (`depot-cible-sluis`).

---
## Deux moteurs

| Moteur | Outil | Preuve |
|---|---|---|
| **Configuration + durcissement** | `salt-ssh`, idempotent, sur conteneur ou VM | la réexécution est sans effet |
| **Déploiement applicatif** | GitOps : la branche est la source de vérité | tests post-déploiement, **retour arrière automatique** s'ils échouent |

Build **distroless** en production : il réduit la surface d'attaque. Il ne l'objective pas : c'est le **gate conteneur** du plancher qui scanne l'image avant le registre.

---
## Selon l'archétype

- **stateless** : infra simple, ni base ni sauvegardes.
- **stateful** : provisionnement de la base, **sauvegardes**, restaurations **testées** ; la migration de schéma est irréversible.
- **API-first** : passerelle, quotas, versions d'API en parallèle.
- **full-stack** : pages Astro statiques (CDN) + backend conteneurisé.

---
## Les points irréversibles

- le **durcissement** serveur ;
- le **mapping branche → environnement** ;
- la **migration de schéma** ;
- la **rotation de secret**.

> Louer le réversible, posséder l'irréversible ; au doute, traiter comme irréversible.

À chacun : l'agent présente le motif et l'état, **l'humain valide**.

---
## Sortie et coût

- On reboucle tant que la convergence n'est pas stable ou qu'un gate bloque.
- On sort quand **le réapply est sans diff et les gates sont verts**.
- En déploiement, retour arrière si les tests échouent : **la sortie n'est jamais un état non vérifié**.

**Peu de tokens, fort wall-clock** : la convergence se prouve par des cycles d'application et d'observation, pas par génération.
