# Skill — Déploiement progressif (rolling release sans coupure, retour arrière automatique)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué à la **mise à jour d'un produit en service**. L'outil qui objective est le **gate `rolling`** : une sonde appelle le service pendant toute la mise à jour, et un retour arrière forcé doit rendre la version précédente. Tenu par le [platform engineer](../personas/platform-engineer.md). Compose [`convergence-iac.md`](convergence-iac.md) et [`fiabilite-sre.md`](fiabilite-sre.md) ; sur un hébergement infogéré, [`deploiement-heberge-infogere.md`](deploiement-heberge-infogere.md). Phase E1ter de `../pilote/journeys/exploitation.md`.*

---

## Le trou qu'il ferme

Une livraison qui coupe le service, même une minute, se repousse ; les correctifs s'accumulent, et chaque mise à jour devient plus risquée que la précédente. À l'inverse, une mise à jour sans coupure **et** qui sait revenir seule se fait souvent, par petits pas.

## Le cercle pour une mise à jour

- **Conception** — la version à mettre en service est déjà validée (porte `release` ou correctif) ; on écrit le **critère de retour arrière** (smoke public rouge, taux d'erreurs au-dessus du budget) **avant** de commencer.
- **Construction** — selon la cible (ci-dessous).
- **Résultat** — la nouvelle version sert tout le trafic, ou l'ancienne a été remise.
- **Évaluation** — le **gate `rolling`** : zéro erreur 5xx pendant la mise à jour, puis un retour arrière forcé rend la version précédente.
- **Amélioration** — chaque retour arrière devient un test, et le budget d'erreur se recale.

## Selon la cible

| Cible | Mécanique | Retour arrière |
|---|---|---|
| **Kubernetes** (k3s local, cluster de production) | `RollingUpdate` avec `maxUnavailable: 0` ; `readinessProbe` sur la santé applicative, pas seulement sur le port ; `PodDisruptionBudget` ; un pod d'abord, le smoke public, puis le reste | `rollout undo`, automatique si le smoke est rouge |
| **Hébergement infogéré** (instance unique) | la séquence B de `../pilote/roles/deployeur-heberge.md` : ancienne version gardée sur le serveur, bascule unique | celle de la séquence B |

Sur une instance unique, **il n'y a pas de rolling** : on le dit, plutôt que de le simuler.

## Le schéma de la base : élargir, puis resserrer

L'ancienne et la nouvelle version tournent ensemble pendant la mise à jour : elles doivent toutes deux lire le même schéma. Une migration se découpe donc en deux releases :

1. **élargir** (*expand*) : ajouter colonnes et tables, sans rien retirer ; les deux versions fonctionnent ;
2. **resserrer** (*contract*) : retirer l'ancien, dans une release suivante, quand plus aucune version ne s'en sert.

Une migration qui ne se découpe pas reste un **arrêt** : point irréversible « migration de schéma en production » de `../pilote/arbitrage.md`.
