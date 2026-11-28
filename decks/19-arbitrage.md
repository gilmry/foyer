---
titre: L'arbitrage, la modalité et jamais la destination
resume: L'IA prépare la preuve, l'humain décide la modalité. Une hiérarchie de veto lexicographique pour tous les choix hybrides, et un protocole fixe à chaque point irréversible.
sources: pilote/arbitrage.md, skills/arbitrage-hybride.md, tools/gates/ADR-outillage.md, pilote/defaults.md
---
# L'arbitrage

> **L'IA prépare et présente la preuve ; l'humain décide la *modalité*, jamais la destination.**

---
## Destination fixée, modalité tranchée

- **La destination est fixée** : kit hexagonal, contrat matérialisé, îlots d'abord.
- **Ce qui se tranche** : le moment, le séquençage, la mécanique de bascule, le retour arrière, les dérogations tracées en ADR.

L'IA propose l'ordre optimal ; l'humain peut l'**infléchir** pour une raison opérationnelle (urgence, équipe, calendrier), en partant de sa proposition.

---
## Le filtre « vibe codeur »

Un point ne remonte au PO **que s'il est irréversible et formulable en langage métier**.

- Tout choix technique réversible est **tranché par l'agent** avec son défaut, **annoncé en une phrase**, sans vote.
- Archétype, pile, ORM ou SQL, base de développement, substrat : **des défauts, jamais des questions**.
- On reformule en métier : « supprime-t-on définitivement ? » plutôt que « hard delete ? ».

> Si un mot devrait être cherché sur Google par le PO, **c'est un défaut, pas une question**.

---
## Le protocole, à chaque point atteint

1. **Ne pas exécuter** la bascule.
2. **Assembler la preuve** exigée par le point, la joindre au registre.
3. Écrire une entrée **🔴 « arbitrage en attente »**.
4. **Présenter** l'état, la preuve, et une question de modalité à 2 ou 3 options.
5. **S'arrêter** et rendre la main ; ne rien committer d'irréversible.
6. Quand l'humain tranche : **ADR**, entrée passée en ✅, puis exécution de la modalité choisie.

---
## Des points, par moment du cycle

| Moment | Exemples |
|---|---|
| **Rétrofit** | bascule de stack, bascule backend, rendu îlots, suppression d'un périmètre legacy |
| **Conception** | découpage de release (question métier), choix du barreau (Scrum, Nexus, SAFe) |
| **Promotion** | promouvoir une branche, no-go du pentester |
| **Exploitation** | migration de schéma, rotation de secret, bascule de domaine, données réelles, correctif majeur, notification |
| **Cycle de vie** | refus d'export, date de fin, destruction |

---
## La livraison de routine

Un **redéploiement** est livré **sans question** quand tous les gates bloquants sont verts.

- **Seul arrêt : la migration de schéma**, avant tout envoi.
- Bascule de domaine et données réelles restent des arrêts, mais ne se présentent jamais dans un redéploiement.
- Un correctif de sécurité **mineur** est une livraison de routine.
- **Livrer n'est pas promouvoir** : on livre une branche dont la promotion est déjà jugée.
- **Le retour arrière automatique n'est pas un arbitrage** : il est réversible et prévu.

---
## Une seule question sous quatre surfaces

| Axe | Pôle réversible / souverain | Pôle exposé |
|---|---|---|
| **Substrat** | on-premise | cloud |
| **Origine** | open source | propriétaire |
| **Support** | auto-maintenu | avec support |
| **IA** | modèle souverain | API tierce |

Aucun pôle n'est bon en soi. Ce qui compte, c'est **de pouvoir en répondre**.

---
## Trois étages de souveraineté

- **Résidence** : *où* ça tourne. Résider quelque part n'est pas en être souverain.
- **Souveraineté des données** : *qui peut contraindre l'accès* (juridiction, clés, lois extraterritoriales).
- **Souveraineté de capacité** : *puis-je inverser, substituer, reprendre la main*. L'étage le plus souvent oublié.

> **Louer le réversible, posséder l'irréversible ; au doute, traiter comme irréversible.**

---
## La hiérarchie de veto

**altérité → réversibilité → érosion → coût**, dans cet ordre. Un étage ne se rachète **jamais** par le suivant.

- **Altérité** : un tiers non consentant est touché. C'est une contrainte, et elle prime tout.
- **Réversibilité** : peut-on défaire ?
- **Érosion** : glisse-t-on vers « assez fiable pour qu'on cesse de vérifier » ?
- **Coût** : en dernier, jamais en premier.

Un outil moins cher qui expose des données de patients à une juridiction étrangère **perd sur l'altérité** : le coût n'est même pas examiné.

---
## La grille appliquée

L'ADR d'outillage applique la grille, ligne par ligne, à une trentaine d'outils DevSecOps : retenus, écartés avec l'axe qui tranche, trous assumés.

- **Le coût n'y départage aucune ligne.**
- **L'érosion** est le seul axe qui dépend du **temps** : un choix qui passait hier peut échouer aujourd'hui. Il se **réexamine** sur signaux (licence, gouvernance, abandon, format de sortie).

---
## Dépendances héritées, dépendances assumées

- Une dépendance **subie** (héritée d'un choix amont, d'un standard) se fait **remonter**.
- Une dépendance **assumée** (le SaaS choisi, le cloud retenu) est **pleinement imputable**.
- Tout choix hybride non trivial se trace en **ADR**.
- Les choix irréversibles : **validation humaine et enforcement au substrat**, jamais dans l'agent seul.
