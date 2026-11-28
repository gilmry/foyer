---
titre: L'abaque coût et capacité
resume: La boucle appliquée à l'anticipation : le superviseur domine le coût de fabrication, le récurrent gouverne la rentabilité, la mémoire fixe le mur, le scaling est un escalier.
sources: skills/abaque-cout-capacite.md, personas/estimateur-capacite-cout.md, bmad/archetypes.md
---
# L'abaque coût et capacité

Conception = une hypothèse de coût et d'empreinte. Évaluation = l'abaque. Amélioration = le recalage par la télémétrie.

> Les formules se généralisent ; les **constantes** sont des priors `[caler]`, à remplacer par du mesuré dès le premier projet.

---
## Le coût de fabrication

`coût ≈ stories × tours par story × coût d'un tour + (stories × jours par story ÷ ratio de supervision) × coût d'un binôme par jour`

- Le coût d'un tour (les tokens) est **négligeable** dans le total.
- **Le poste dominant est le superviseur**, pas le modèle. Optimiser les tokens ne déplace presque rien.
- Calibrage : `stories ≈ scénarios BDD ÷ 4` (les quatre classes de tests).

---
## Le ratio de supervision : un plafond, pas une variable

- C'est le nombre d'agents qu'un binôme tient en parallèle : le **plafond « répondre-de »**.
- Au-delà, on ne peut plus répondre de ce qui est produit.
- Plus de parallélisme : on ajoute un binôme (une **marche d'escalier**), pas seulement des agents.
- Le binôme n'est pas un surcoût à raboter : c'est un **investissement** dans la transmissibilité et contre le *bus factor* de 1.

---
## Le récurrent gouverne la rentabilité

`opex par mois = infra + maintenance du code + support`

> **À l'échelle, le support et la maintenance gouvernent la rentabilité, pas la fabrication.**

La fabrication se paie une fois ; le support, multiplié par la base d'utilisateurs, l'écrase.

Le levier : **réduire les tickets par utilisateur** (libre-service, documentation vivante, boucle d'adoption).

---
## Deux seuils à ne pas confondre

- **Surplus mensuel positif** (revenu > opex) n'est pas le **retour sur investissement** : le cumul doit encore amortir la fabrication.
- **Le creux de trésorerie** = le point le plus bas du surplus cumulé = **le besoin de financement**. C'est souvent lui qui tue un projet, pas le ROI.
- Le ROI **financier** et le ROI **social** (coût évité) ne se pilotent pas avec les mêmes leviers.

---
## L'empreinte : la mémoire, pas le disque

- Ce qui tient la performance, c'est le **working set en RAM** (lignes chaudes et index).
- L'empreinte par utilisateur **croît dans le temps**, même à base constante : les entités *accumulatives* (audit, transactions, votes) s'empilent.
- `pression = working set ÷ RAM utile de la base`

La RAM utile de la base est **un reste** : celle du nœud, moins le système, l'orchestration, le proxy, l'application et une marge.

---
## Le scaling : un escalier, pas une pente

| Palier | Effet mémoire | Effet coût |
|---|---|---|
| **VPS + compose** | plafond = capacité du nœud | nœuds × prix + stockage |
| **K3s** | le plan de contrôle (~700 Mo `[caler]`) ampute la RAM de la base | nœuds plus gros, haute disponibilité |
| **Kubernetes managé** | nœuds dimensionnés, plusieurs zones | répartiteur, managé, HA, stockage multizone |

Franchir un palier trop tôt : un surcoût visible sans gain. C'est un **arbitrage** et un **ADR**.

---
## Le levier DDD : extraire pour soulager

Une entité **à forte cardinalité** (capteurs, journaux massifs) dans la base relationnelle sature le working set des données métier chaudes.

- Le DDD permet d'**extraire son contexte borné** vers un stockage adapté (base de séries temporelles, objets sous-échantillonnés).
- C'est **le** levier qui recule le mur mémoire.
- C'est aussi un **point irréversible** (migration de données) : ADR, validation humaine.

---
## La forme de la courbe, par archétype

- **stateless** : quasi linéaire, élastique, bon marché ; pas de centre de coût base.
- **stateful** : **la base est le centre de coût** ; scaling par marches.
- **API-first** : versioning et contrat sont les points irréversibles.
- **full-stack** : les sept couches, l'empreinte la plus lourde.

---
## Discipline de lucidité

- Tout `[caler]` est un **prior** falsifiable, à remplacer par du mesuré.
- On distingue toujours le **mesuré** (réel, sourcé) du **supposé**.
- Un **tornado de sensibilité** dit où le calage compte le plus : souvent les tickets par utilisateur, le ratio de supervision, le taux d'accumulation.
- Le modèle se valide contre des chiffres **publiés ou réels** ; l'Amélioration est le **recalage par la télémétrie**.
