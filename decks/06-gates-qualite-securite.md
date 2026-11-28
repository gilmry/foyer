---
titre: Les gates qualité et sécurité
resume: Un plancher mécanique court qui bloque, une exigence de jalon qui remonte au jugement, et un contrat CLI identique en local et en CI.
sources: skills/gates.md, pilote/gates/README.md, tools/gates/ADR-outillage.md
---
# Les gates qualité et sécurité

L'outil qui objective le code et les artefacts.

---
## Deux registres, à ne jamais confondre

| | **Plancher mécanique** | **Exigence de jalon** |
|---|---|---|
| Qui tranche | la CI, sans exception | l'humain, en gate review |
| Critère d'entrée | objectivable **et** irréversible | tout le reste |
| Ce que ça produit | un build rouge | un rapport à trier |
| Reboucle par | correction puis relance | le jugement |

Un blocage posé sur un critère discutable se fait contourner en `--no-verify`, et emporte la crédibilité de ceux qui ne se discutent pas.

---
## Le plancher : deux critères, pas un

1. **Objectivable** : la machine tranche sans jugement.
2. **Irréversible** : ne pas vérifier maintenant **perd** l'information.

| Gate | Pourquoi c'est irréversible |
|---|---|
| **Secrets** | un secret poussé est fuité ; la rotation ne défait pas la fuite |
| **SBOM** (CycloneDX) | l'arbre de dépendances d'un build passé ne se reconstitue pas |
| **Vulnérabilités conteneur** | même logique, sur l'artefact déployé |
| **Migration réversible** (stateful) | une migration sans retour jouée en production ne se défait pas |

---
## Ce qui n'est pas au plancher, et pourquoi

**La provenance IA** : irréversible, mais pas objectivable. Vérifier une dérogation de l'AI Act est un jugement sur la finalité. Un gate qui prétendrait la contrôler vérifierait un substitut et passerait au vert à tort.

> Une assurance fausse est pire qu'une absence de gate.

Sans image livrée (binaire sur un hébergement infogéré), le gate conteneur est **sans objet** ; SBOM et dépendances restent dus.

---
## L'exigence de jalon

Un rapport, jamais un build cassé, au **seuil du niveau CyFun®** visé (Essential par défaut pour un produit qui garde des données d'utilisateurs).

- **Qualité interne** : format, lint, types, complexité, code mort, couverture (la plus haute sur le domaine).
- **Sécurité** : SAST, SCA, licences, DAST, injection de prompt si le produit embarque un LLM.
- **Provenance IA** : modèle et endpoint consignés, juridiction, journal restreint.
- **Provenance SLSA** : exigible sous le CRA ; angle mort surveillé.

Un finding SAST est un **jugement de triage** : le bloquer le fait contourner, pas corriger.

---
## Imposer le format, jamais l'outil

Le gate porte sur un **contrat d'échange** : **SARIF** pour les findings, **CycloneDX** pour le SBOM.

1. **Réversibilité** : un outil qui exporte un format ouvert reste substituable.
2. **Autonomie du grain** : chaque équipe choisit l'outil dont elle répond.

Déjà éprouvé : en décembre 2024, Semgrep restreint la licence de ses règles communautaires ; Opengrep prend le relais **sans modifier les jobs CI**, parce que le contrat portait sur le format.

---
## Le contrat d'exécution

> Un gate = **une commande CLI stable** avec un **code de sortie** : 0 = 🟢, ≠ 0 = 🔴.

- Les **mêmes commandes** en local et en CI.
- Le rôle `gate-runner` les invoque dans l'ordre et **lit le code de sortie**, jamais « à l'œil ».
- Les commandes exactes vivent dans l'`AGENTS.md` du **projet cible**.

---
## Le registre des gates

| Gate | Moment | Bloquant |
|---|---|---|
| `plancher` · `verify` | avant tout code, puis à chaque build | oui |
| `unit` · `bdd` · `integration` | domaine, application, adaptateurs | oui |
| `contrat` | après la couche contrat | oui |
| `e2e` | frontend | oui |
| `caracterisation` · `visuel` | rétrofit, bascules | oui |
| `deploiement` | avant tout déploiement sur un hébergeur | oui |
| `promotion` | avant de promouvoir une branche | oui |
| `doc-vivante` | avec la fonctionnalité | non |

---
## Mettre les gates en place : une story habilitante

- **Le plancher d'abord** : il capte l'information irrécupérable ; chaque jour sans lui est une perte sèche.
- L'exigence de jalon ensuite.
- L'agrégateur en dernier.

**Angle mort surveillé** : le SBOM et la provenance IA sont les gates qu'on est tenté de couper après plusieurs cycles sans rien trouver. C'est précisément le moment où ils redeviennent irremplaçables.
