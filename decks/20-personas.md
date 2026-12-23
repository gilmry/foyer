---
titre: Les personas, qui tient le cercle et à quel grain
resume: Des invariants qui montent avec l'échelle, des gardiens de tags, le cadrage et la conformité, l'exploitation, et des personas conditionnels activés par le barreau.
sources: personas/README.md, personas/chasseur-de-failles.md, Gouvernance-emboitee.md, Manifeste-Foyer.md, skills/cycle-dev.md
---
# Les personas

Qui tient le cercle, et à quel grain. Chacun **compose** des skills, aucun ne les duplique.

---
## L'architecte solution : l'agent lui-même

Il n'a pas de fichier de persona : c'est **l'agent du Manifeste**.

- Il tient la **méta-boucle ADR/ADM** : toute décision structurante se trace en ADR.
- En conception, il est l'**Architecte** de BMAD.

---
## Les invariants : un persona, qui scale

| Persona | Ce qu'il tient |
|---|---|
| **Chef de projet** | WBS, Gantt, coût, cadre |
| **CSI engineer** | le processus et l'estimation (dogfooding) |
| **Support engineer** | l'usage et les doléances (RACE, RICE) |
| **Estimateur capacité et coût** | TCO, ROI, empreinte (FinOps) |

Ils sont là quel que soit le barreau ; ils montent avec lui.

---
## Les gardiens de tags

Ils relisent chacun **leur classe de tests** : l'agent qui écrit les tests et le code ne juge pas seul.

| Persona | Classe, moment |
|---|---|
| **Architecte sécurité** | `@security`, conception (modèle de menaces, exigences `SEC-xxx`) |
| **AppSec** | `@security`, au bleu (revue de code) |
| **Testing engineer** | `@negative`, `@edge` |
| **Pentester** | réfutation de chaque story, sixième temps du cycle *(produit exposé)* |
| **Chasseur de failles** | toutes les briques assemblées, à l'intégration *(produit exposé)* |
| **Testeur exploratoire** | l'imprévu et l'UX *(full-stack)* |

---
## Le cadrage et la conformité

En phase A, puis revus en exploitation :

- **Stratège produit-marché** : le test de vérité du besoin, le marché calculé par le bas.
- **Chercheur UX** : l'expérience nourrit le domaine *(full-stack)*.
- **DPO** : registre, analyse d'impact, sous-traitants.
- **Veilleur réglementaire** : textes applicables, fiche de conformité, cibles sectorielles.
- **Juriste contrats** : conditions, SLA dérivé du SLO, réversibilité *(produit vendu)*.

---
## L'exploitation

- **Mainteneur sécurité** : triage et correctif de sécurité en production.
- **Platform engineer** : convergence, mise à jour progressive, déploiement.
- **Support engineer** et **growth engineer** : l'usage, l'acquisition.

---
## Les conditionnels au barreau

Activés selon l'échelle, décidée au Gantt :

| Barreau | Personas |
|---|---|
| **Scrum** | Scrum Master, Lead developer |
| **Runtime / ITIL** | Platform engineer |
| **Mode commerce** | Growth engineer |
| **Nexus** | Nexus Integration Team |
| **SAFe** | RTE |

> Le barreau monte avec le parallélisme ; les invariants montent avec lui, les conditionnels s'activent.

---
## Registre guidance

Tous les personas sont du **registre guidance** : ils orientent le jugement.

L'**enforcement** reste aux hooks et aux gates. Un persona ne remplace jamais une commande qui sort en erreur.

Où chacun agit, phase TOGAF par phase : la gouvernance emboîtée.
