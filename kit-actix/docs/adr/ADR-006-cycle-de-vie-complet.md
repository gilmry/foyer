# ADR-006 — Le cycle de vie complet d'un produit, de l'idée à l'archivage légal, piloté depuis l'UI Foyer

- **Statut** : **accepté par le superviseur le 2026-11-29**
- **Date** : 2026-11-28
- **Périmètre** : `pilote/` du dépôt Foyer (parcours, registre, arbitrage) et l'UI Foyer (ADR-005)
- **S'articule avec** : ADR-002 (protection par personne, crypto-shredding), ADR-004 (Kubernetes
  par zone), ADR-005 (UI Foyer) ; PR #51 (correctif de sécurité, SRE, support trois lignes).

## Contexte

Le PO veut piloter **depuis l'UI Foyer** tout le cycle de vie d'un produit : de l'idée à la mise
en production, puis l'exploitation, les correctifs de sécurité, les mises à jour en rolling
release, l'export des données et, au décommissionnement, l'archivage légal.

Le pilote couvre aujourd'hui une partie de ce chemin :

| Étape du cycle | Ce qui existe | État |
|---|---|---|
| Idée, conception | porte `nouveau`, `bmad/` (TOGAF A à F), rôle `conception-bmad` | sur `main` |
| Reprise d'un existant | porte `retrofit` | sur `main` |
| Fabrication, mise en production | portes `nouveau` et `release`, phase L, rôle `deployeur-heberge` | sur `main` |
| Exploitation | porte `exploitation` (E0 à E3), v0 | sur `main`, enrichie par #51 |
| Correctif de sécurité | phase E1bis, skill `correctif-securite`, persona mainteneur sécurité | **PR #51, non fusionnée** |
| Mise à jour en rolling release | séquence B du déployeur : bascule puis retour arrière si le smoke est rouge | **partiel** : rien pour un déploiement progressif sur Kubernetes |
| Export des données | personas DPO et juriste (réversibilité) dans #51, aucune mécanique | **absent** |
| Décommissionnement, archivage légal | une ligne du persona DPO dans #51 | **absent** |

## Décision

### 1. Le cycle de vie se lit comme une suite de portes, et l'UI le montre en frise

On garde le principe du pilote : **une porte par moment du cycle**, avec un parcours, des rôles,
des gates et des points irréversibles. Deux portes s'ajoutent, et l'exploitation gagne une phase :

```
idée ─▶ nouveau | retrofit ─▶ L livrer ─▶ exploitation ──────────────────────▶ decommissionnement
                     ▲                      ├─ E1    convergence                  D0 … D5
                     └──── release ◀────────├─ E1bis correctif de sécurité (#51)
                                            ├─ E1ter rolling release
                                            ├─ E2    usage, support
                                            ├─ E3    recalage
                                            └─ export (à la demande, toute la vie du produit)
```

- **`export`** est une **porte ponctuelle**, comme un correctif : elle s'ouvre sur une demande
  (une personne exerce ses droits d'accès ou de portabilité ; un client demande la réversibilité)
  et se ferme quand l'export est remis et prouvé. Elle coexiste avec `exploitation`.
- **`decommissionnement`** est la **seule porte qui ferme les autres** : à sa sortie, le registre
  est clos et la porte `exploitation` aussi.
- L'UI Foyer affiche une **frise du cycle de vie** par produit. La porte active et la phase en
  cours y sont allumées, et chaque phase hydrate ses composants (point 4).

### 2. Rolling release : la mise à jour ne coupe pas le service et sait revenir

Nouvelle phase **E1ter** de la porte `exploitation`, pour une version déjà validée par une porte
`release` ou par un correctif :

- **Sur Kubernetes (k3s local, Sluis)** : `RollingUpdate` avec `maxUnavailable: 0`. Une
  `readinessProbe` sur la santé applicative, pas seulement sur le port. Un `PodDisruptionBudget`.
  On avance par lots : d'abord un pod, puis le smoke public, puis le reste. Le retour arrière se
  fait par `rollout undo`, automatiquement si le smoke est rouge.
- **Sur un hébergement infogéré** : la séquence B du déployeur reste la règle, avec l'ancienne
  version gardée sur le serveur et une bascule unique. Il n'y a pas de rolling possible sur une
  instance unique, et on le dit plutôt que de le simuler.
- **Schéma** : une migration se découpe en *expand / contract*. L'ancienne et la nouvelle version
  doivent tourner ensemble sur le schéma élargi. La phase *contract* est une release suivante.
  Une migration qui ne se découpe pas reste un **arrêt** (`pilote/arbitrage.md`).
- **Gate `rolling`** (k8s) : pendant la mise à jour, une sonde appelle le service en continu.
  Zéro 5xx est attendu, puis un retour arrière forcé doit rendre la version précédente.

### 3. Export et décommissionnement : la protection par personne impose l'ordre

Les données personnelles sont chiffrées avec **une clé par personne** (ADR-002) : détruire la clé,
c'est effacer. Deux conséquences guident les deux nouvelles portes :

- **Exporter avant de détruire.** Un export de portabilité ou de réversibilité se fait **en
  clair, pour son destinataire seulement** : un format ouvert (JSON et CSV, avec un manifeste et des
  empreintes), chiffré pour ce destinataire, avec un lien à durée courte. L'export n'est jamais
  conservé par Foyer.
- **L'archivage légal ne survit pas au crypto-shredding par accident.** Ce que la loi oblige à
  conserver est **sorti dans une archive scellée** avant toute destruction de clé :
  - l'archive est chiffrée par une **clé age d'archive**, distincte des clés de production, et
    remise à ses détenteurs (les noms ne figurent pas dans le dépôt) ;
  - elle porte un manifeste (catégories, base légale, durée, date de destruction prévue) et des
    empreintes horodatées ;
  - elle est stockée hors de l'hébergeur du produit, en S3 *object-lock*, comme la cible de
    Velero.

  Le reste est détruit par crypto-shredding.

Porte **`decommissionnement`**, en six phases :

| Phase | Faire | Rôle porteur | Point irréversible |
|---|---|---|---|
| D0 Décision | date de fin, annonce aux utilisateurs et aux clients, préavis contractuel | PO, juriste contrats | **la date de fin** |
| D1 Gel | écritures fermées, service en lecture seule, dernière sauvegarde vérifiée | déployeur | — |
| D2 Restitution | exports de portabilité et de réversibilité remis et accusés | DPO | — |
| D3 Archive légale | catégories à conserver, base légale et **durée fixées par le juriste et le DPO**, archive scellée, restauration de l'archive prouvée | DPO, juriste | — |
| D4 Destruction | crypto-shredding des clés par personne, suppression de la base, des sites, des secrets, des sauvegardes hors archive ; DNS rendu par l'humain | déployeur | **la destruction** |
| D5 Clôture | procès-verbal de destruction (ce qui est détruit, ce qui est archivé, jusqu'à quand), registre clos, rappel de destruction de l'archive à échéance | arbitre | — |

Deux gates bornent la porte : **`restauration-archive`** (l'archive scellée se rouvre avec la clé
d'archive seule, sur une machine vierge) avant D4, puis **`destruction`** après D4 (aucune ressource
du produit ne répond plus, et aucune donnée hors archive n'est lisible, même depuis une
sauvegarde). Le gate `restauration-cle` existant sert de modèle au premier, et le gate
`effacement` au second.

### 4. Ce que l'UI ajoute

Le journal d'événements de l'ADR-005 garde ses cinq types. Deux nouveaux s'y ajoutent, `porte`
(ouverture ou fermeture d'une porte) et `livraison` (version en service, version précédente).
Correspondance :

| Événement ou bouton | Composant hydraté |
|---|---|
| `porte *` | frise du cycle de vie, porte allumée |
| `livraison *` | carte de version : en service, précédente, bouton « revenir » (qui lance la commande) |
| `gate rolling` | courbe des réponses pendant la mise à jour, 5xx en tête |
| porte `export` | suivi de la demande : destinataire, format, empreinte, accusé de réception |
| porte `decommissionnement` | liste D0 à D5, chaque point irréversible en carte d'arbitrage |

Comme dans l'ADR-005, un bouton **lance la commande Foyer dans le terminal** et observe. L'UI ne
détruit rien elle-même. Les deux points irréversibles du décommissionnement sont des arbitrages du
PO, et ne s'automatisent jamais, même quand les gates sont verts.

## Alternatives écartées

- **Tout mettre dans la porte `exploitation`** : le décommissionnement ferme les autres portes et
  a ses propres irréversibles. Le loger dans une porte « qui ne se ferme jamais » le rendrait
  illisible.
- **Archiver la base telle quelle, avec ses clés** : on conserverait des données que la loi
  n'impose pas, et le droit à l'effacement serait vidé de son sens.
- **Rolling release sur l'hébergement infogéré par deux sites en alternance** : possible, mais cela
  double la base ou la partage entre deux versions. Écarté tant que le palier 0 suffit, à rouvrir
  avec Sluis.

## Conséquences

- Le dépôt Foyer gagne deux parcours, `pilote/journeys/export.md` et
  `pilote/journeys/decommissionnement.md` (v0, à recaler sur le premier cas réel). Il gagne aussi
  la phase E1ter dans `exploitation.md`, deux skills (`export-donnees`, `decommissionnement`) et les
  arbitrages correspondants dans `pilote/arbitrage.md`. Q0 passe de quatre à six réponses. Tout
  cela se référence dans `opencode.json`, `AGENTS.md` et `CLAUDE.md`, et **s'empile sur la PR #51**
  (E1bis et les personas DPO et juriste en dépendent).
- Le registre gagne un bloc « Cycle de vie » : portes passées, version en service et précédente,
  et, au décommissionnement, la référence de l'archive (son empreinte et son échéance, **jamais sa
  clé**).
- Le kit-actix gagne : l'export par personne (route authentifiée, la sienne seulement), les
  manifestes Kubernetes du rolling (`maxUnavailable: 0`, PDB, readiness applicative), et les gates
  `rolling`, `export`, `restauration-archive` et `destruction`.

## Points ouverts

- **Durées de conservation** par catégorie et par pays : à fixer par le juriste et le DPO.
  `[à compléter]`.
- **Détenteurs de la clé d'archive** et leur nombre : à décider avec les quatre clés de production.
- Notification aux autorités en cas de destruction anticipée ou d'incident pendant le gel.
- Rolling release sur l'hébergement infogéré (alternance de deux sites) : à rouvrir avec Sluis.
