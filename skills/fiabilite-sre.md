# Skill — Fiabilité (SRE)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué à l'exploitation. Le SRE (*Site Reliability Engineering*) traite l'exploitation comme un problème de développement : on automatise ce qui se répète. L'outil qui objective est le **budget d'erreur**, mesuré contre un objectif de service écrit à l'avance. Tenu par le persona [platform engineer](../personas/platform-engineer.md). Compagnon de `convergence-iac.md` (état déclaré ↔ état observé) et de `deploiement-heberge-infogere.md` : eux disent si le serveur est conforme, celui-ci dit si le **service** l'est pour l'utilisateur.*

---

## Le cercle pour la fiabilité

- **Conception** — tu écris l'**objectif de service** (SLO) avant la mise en production : quelques indicateurs vus par l'utilisateur (disponibilité, temps de réponse, taux d'erreur sur les parcours de référence), et la cible de chacun.
- **Construction** — tu **instrumentes** ces indicateurs (SLI) et tu poses les alertes.
- **Résultat** — le service tourne.
- **Évaluation** — le **budget d'erreur** consommé sur la période.
- **Amélioration** — post-mortem, automatisation, ou gel des nouveautés.

## Le budget d'erreur

Un objectif de 99,9 % de disponibilité laisse environ **43 minutes** d'indisponibilité par mois de 30 jours. C'est un budget :

- **budget restant** → on livre des nouveautés ;
- **budget épuisé** → on gèle les nouveautés et on stabilise, jusqu'à la période suivante.

Le budget donne au chef produit un critère **objectif** pour arbitrer entre nouveauté et fiabilité, au lieu d'une discussion d'opinions. L'objectif lui-même est un choix : trop haut, il coûte plus qu'il ne rapporte ; il se calibre sur ce que l'utilisateur remarque réellement.

## Trois pratiques

1. **Livrer de façon réversible.** Déploiement progressif quand l'infrastructure le permet, retour arrière en une action, migrations de schéma découplées du déploiement du code, interrupteurs de fonctionnalité. Un déploiement qu'on ne sait pas annuler est bloqué (veto de **réversibilité**). Sur un hébergement infogéré, c'est la séquence B du déployeur.
2. **Alerter sur les symptômes.** Une alerte porte sur ce que vit l'utilisateur (erreurs, lenteur d'un parcours), pas sur chaque détail technique. Une alerte qui n'exige aucune action est supprimée : la fatigue d'alerte fait ignorer la vraie.
3. **Traiter l'incident.** **Rétablir d'abord** (retour arrière, contournement), comprendre ensuite. Puis un **post-mortem sans recherche de coupable** : chronologie, cause racine, actions correctives. Chaque action devient un test, une alerte ou une automatisation, dans le backlog commun (`cycle-dev.md`).

## La règle d'or du porteur seul

**Toute tâche d'exploitation faite deux fois à la main est automatisée la troisième.** L'objectif : qu'un incident ordinaire se résolve sans intervention humaine la nuit, et qu'un autre membre du réseau puisse reprendre l'exploitation à partir des standards, sans dépendre de la mémoire d'une personne.

## Points sensibles — la grille de veto

- **Altérité** — un incident qui touche les données de tiers bascule dans le processus d'incident de sécurité, et peut déclencher une obligation de notification (`correctif-securite.md`) : **l'humain décide**.
- **Réversibilité** — le gel des nouveautés est réversible ; une promesse contractuelle ne l'est pas. Le **SLA** promis au client se dérive du SLO **tenu**, jamais l'inverse : on ne promet que ce que l'exploitation a déjà prouvé.

## Lien ITIL

Ces pratiques sont la mise en œuvre technique de pratiques ITIL, pas un cadre concurrent : gestion des mises en production (pratique 1), surveillance et événements (2), gestion des incidents et des problèmes (3), gestion des niveaux de service (le SLO, puis le SLA).

## Coût

Peu de tokens, fort wall-clock d'observation. Le coût caché est l'objectif trop ambitieux : chaque « neuf » de plus coûte environ dix fois plus cher à tenir.

---

*Registre guidance / trace. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
