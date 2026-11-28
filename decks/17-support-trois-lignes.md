---
titre: Le support à trois lignes et le shift left
resume: Chaque résolution en deuxième ou troisième ligne produit de quoi la résoudre en première ligne la fois suivante.
sources: skills/support-trois-lignes.md, skills/documentation-vivante.md, skills/adoption.md
---
# Le support à trois lignes

L'outil qui objective : la **ligne de résolution**. Une demande résolue plus haut que nécessaire est un trou de documentation ou de test.

---
## Le principe : déplacer la résolution vers la gauche

Chaque résolution en deuxième ou troisième ligne produit de quoi la résoudre **en première ligne** la fois suivante.

Dans Foyer, ça tient parce que **la documentation naît des tests** : si l'interface change, le test casse et la documentation se régénère. Elle ne dérive pas en silence.

---
## Les trois lignes

| Ligne | Qui | Ce qu'elle fait | Ce qu'elle produit |
|---|---|---|---|
| **L1** | agent d'assistance | répond depuis la documentation vivante et les vidéos des parcours | rien de nouveau : la réponse existait |
| **L2** | agent de diagnostic | lit les journaux, reproduit en préproduction, propose un contournement | une **fiche de connaissance** pour la L1 |
| **L3** | chef produit ou agent de développement | corrige la cause racine par un tour de cycle | un **correctif**, un **test de non-régression**, un **test E2E**, donc une vidéo et une page pour la L1 |

---
## Le signal produit

> Une demande sans parcours documenté est un parcours **sans test E2E**.

Elle est consignée comme **trou de couverture**, dans le backlog commun, et elle rouvre un rouge.

---
## Les règles d'escalade

- **Altérité** : une demande qui touche les données ou les droits d'un tiers (fuite suspectée, accès indu) monte **directement en L3** et ouvre le processus d'incident de sécurité.
- **Réversibilité** : une action irréversible côté utilisateur (suppression, paiement) n'est **jamais** exécutée par la L1 sans confirmation humaine.
- **Texte externe** : ce qui lit une demande n'a aucun droit ; ce qui agit lit la proposition et les preuves brutes.

---
## Les indicateurs

- Le **taux de résolution en L1**, qui doit monter avec le temps : c'est la preuve que le shift left fonctionne.
- Le nombre de fiches et de tests E2E produits par les escalades.
- Les demandes sans parcours documenté.
- Le délai de résolution par ligne.

---
## Le coût, et l'asymétrie voulue

- Peu de tokens par demande.
- Le coût est dans la **L3**, qui consomme un tour de cycle complet.
- Chaque escalade bien bouclée **réduit les suivantes**.

En ITIL : centre de services, gestion des incidents, des problèmes et des connaissances.
