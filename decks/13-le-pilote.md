---
titre: Le pilote, la méthode rendue exécutable
resume: Un lanceur, une question Q0 à six portes, une boucle « next », un registre d'état partagé, et des adaptateurs fins par outil.
sources: pilote/README.md, pilote/BOOTSTRAP.md, pilote/parcours.md, pilote/state.template.md, pilote/defaults.md
---
# Le pilote Foyer

La couche qui rend la méthode **exécutable par des agents**, sur des équipes et des outils hétérogènes.

---
## Pourquoi ce format

Les développeurs travaillent sur Claude Code, les product owners sur ChatGPT ou Qwen.

Le seul dénominateur commun que **tous** les modèles savent lire : **`AGENTS.md` + du Markdown + des scripts**.

- **Le cœur** (`parcours.md`, `journeys/`, `roles/`, `state.template.md`, `gates/`) : des artefacts ouverts, aucun runtime requis.
- **Les adaptateurs** (`adapters/claude/`, `opencode/`, `generic/`) sont **fins** : ils pointent vers le cœur, sans y loger de logique.

---
## Amorçage en une étape

Cloner le dépôt Foyer, puis **donner `pilote/BOOTSTRAP.md` à un agent**. Dans Claude Code, à la racine du dépôt : **`/foyer`**.

1. **Charger le cœur** : `AGENTS.md`, le dispatcher, les défauts, le gabarit de registre, l'arbitrage, le contrat de gates.
2. **Amorcer le contexte** : du code existe ? un legacy ? un registre ? quel archétype probable ?
3. **Poser Q0**, une seule question.
4. **Créer le registre** à la racine du projet cible.
5. **Conduire le parcours**, étape par étape.

---
## Q0 : six portes

| Porte | Quand |
|---|---|
| **nouveau** | on part de zéro |
| **rétrofit** | un legacy en production à faire converger |
| **release** | produit existant, gros incrément à cadrer |
| **exploitation** *(v0)* | produit en production à faire vivre ; s'ouvre seule à la première livraison réussie |
| **export** *(v0, ponctuelle)* | une personne ou un client demande ses données |
| **décommissionnement** *(v0)* | le PO a décidé la fin du produit ; jamais ouverte sur un signal |

Un **signal** ne passe pas par Q0 : il se route par `pilote/signaux.md`.

---
## Les défauts d'abord, les questions métier ensuite

- `defaults.md` est **prioritaire** : tout choix technique réversible est un **défaut annoncé**, pas une question.
- Le PO ne répond qu'à des questions **métier, en langage clair**.
- **Étape 0bis** : sonder l'environnement et choisir le substrat (runtime local, sinon Docker). Le PO **n'installe rien**. Le seul blocage légitime : aucun substrat disponible.

---
## La boucle « next »

1. Lire le registre : porte active, étape courante.
2. Ouvrir le parcours : il désigne le **rôle** et sa condition de sortie.
3. Vérifier les préconditions : rouge, on ne passe pas.
4. **Point irréversible** : ne pas exécuter ; assembler la preuve, inscrire un **🔴 arbitrage en attente**, poser la question de modalité, s'arrêter.
5. Sinon : jouer le rôle, faire passer les gates, mettre à jour le registre, commiter `<porte>(<périmètre>): <étape>`.
6. **Ne pas rendre la main à mi-étape.**
7. Tous les gates bloquants verts, `deploiement` compris → **livrer** (phase L).

---
## Le registre d'état

Un fichier par projet (`PROJET.md`, `RELEASE.md` ou `RETROFIT.md`), **commité**, que le PO et le dev regardent tous les deux :

- porte active, position dans le parcours ;
- périmètres ou backlog ;
- bascules validées (qui, quand, ADR) ;
- **arbitrages en attente 🔴** ;
- statut des gates ;
- cible de déploiement, version en service, livraisons ;
- signaux et demandes d'export.

> **Ni jeton, ni mot de passe, ni nom de compte** : le registre renvoie à un fichier local ignoré par git.

---
## Dix rôles exécutables

| Rôle | Ce qu'il fait |
|---|---|
| `conception-bmad` · `pilotage` | backlog « Agent IA Ready » ; WBS, Gantt, coût, barreau |
| `diagnostic` · `harnais` | rétrofit : mesurer la dérive ; poser gates et caractérisation |
| `extracteur-couche` · `frontend-ilots` | les couches en rouge/vert/bleu ; D1, D2, preuve de valeur |
| `gate-runner` | lancer les gates, lire le code de sortie |
| `verrouillage-convergence` | gates en CI, protection de branche, preuve de convergence |
| `arbitre-de-promotion` | réunir la preuve avant de promouvoir une branche |
| `deployeur-heberge` | livrer sur un hébergement infogéré, retour arrière |

Dans Claude Code : un sous-agent `foyer-<rôle>` par rôle, plus `foyer-persona`.

---
## Les invariants, jamais négociables

1. **Le harnais précède le métier** ; les gates plancher précèdent le code.
2. **L'ordre des couches est une loi** : Domaine → Application → Adaptateurs → Contrat → Frontend D1 → D2.
3. **Un gate rouge = stop** : on corrige la cause.
4. Aux irréversibles : la preuve, et une question de **modalité**, jamais de destination.
5. **La doc vivante est intégrée** : un parcours, rejoué en E2E et en preuve de valeur.
6. **Un commit par étape conclusive** : l'historique raconte la trajectoire.

---
## Rendre la main clairement

À chaque pause, en une ligne :

- **où on en est** ;
- **la prochaine action** ;
- **tout arbitrage 🔴** qui attend une décision humaine.

Côté Claude Code : `/foyer-status`, `/foyer-next`, `/foyer-bascule`. Côté PO : le prompt générique, collé avec le dispatcher et le registre.
