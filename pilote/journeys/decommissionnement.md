# Parcours DÉCOMMISSIONNEMENT (fin de vie, archivage légal, destruction prouvée)

> **Version v0, à recaler sur le premier produit retiré.** Décision tracée :
> [`../ADR-cycle-de-vie.md`](../ADR-cycle-de-vie.md). Fait autorité :
> [`../../skills/decommissionnement.md`](../../skills/decommissionnement.md) (le pourquoi),
> [`../../skills/export-donnees.md`](../../skills/export-donnees.md),
> [`../../personas/dpo.md`](../../personas/dpo.md), [`../../personas/juriste-contrats.md`](../../personas/juriste-contrats.md),
> [`../../personas/platform-engineer.md`](../../personas/platform-engineer.md).

La seule porte qui **ferme les autres**. Elle ne s'ouvre que sur la **décision écrite du PO** : aucun
signal ne la déclenche ([`../signaux.md`](../signaux.md), règle 2).

**L'ordre est imposé** par la protection des données par personne : détruire la clé d'une personne
efface ses données, sauvegardes comprises. Donc on **restitue** et on **archive** d'abord, on
**prouve** que l'archive se rouvre, et seulement ensuite on **détruit**.

## Phase D0 — Décision (PO, juriste contrats)
- **Faire** : assembler la preuve (usage réel, coût, contrats en cours, préavis dus), proposer une
  date de fin et le texte d'annonce aux utilisateurs et aux clients.
- **Point irréversible** : **la date de fin**. Arbitrage 🔴, tranché par le PO, ADR.
- **Sortie** : date de fin au registre, annonce envoyée, porte `decommissionnement` active ; plus
  aucune porte `release` ne s'ouvre.

## Phase D1 — Gel (platform engineer)
- **Faire** : fermer les écritures (service en lecture seule, ou page d'information), faire une
  **dernière sauvegarde** et la **vérifier par une restauration**.
- **Sortie** : service gelé, sauvegarde restaurée avec succès, au registre.

## Phase D2 — Restitution (DPO)
- **Faire** : ouvrir une porte `export` par client sous réversibilité, et proposer l'export à
  chaque personne qui le veut, avant l'échéance annoncée.
- **Sortie** : exports remis et accusés, ou refus écrit de les recevoir.

## Phase D3 — Archive légale (DPO, juriste contrats)
- **Faire** : écrire, par catégorie de données, **ce que la loi oblige à conserver**, sa **base
  légale** et sa **durée** (fixées par le juriste et le DPO, `[à compléter]` ; on n'invente aucune
  durée). Sortir ces données seules dans une **archive scellée** :
  - chiffrée par une **clé d'archive** distincte des clés de production, remise à ses détenteurs
    (leurs noms ne figurent pas dans le dépôt) ;
  - avec un **manifeste** (catégories, base légale, durée, date de destruction prévue) et des
    **empreintes horodatées** ;
  - stockée **hors de l'hébergeur du produit**, sur un stockage qui interdit la modification et la
    suppression avant l'échéance.
- **Gate `restauration-archive`** : l'archive se rouvre avec la clé d'archive seule, sur une
  machine vierge, et son contenu correspond au manifeste.
- **Sortie** : archive scellée, gate vert, référence au registre (empreinte et échéance, **jamais la
  clé**).

## Phase D4 — Destruction (platform engineer)
- **Pré-condition** : D2 fermée, gate `restauration-archive` vert.
- **Point irréversible** : **la destruction**. Arbitrage 🔴 avec la preuve (D1 à D3), tranché par le
  PO. Même avec tous les gates verts, l'agent ne détruit rien sans cette décision.
- **Faire** : crypto-shredding de toutes les clés par personne ; suppression de la base, des sites,
  des secrets, des sauvegardes hors archive, des comptes de service. Le DNS est rendu **par
  l'humain**.
- **Gate `destruction`** : aucune ressource du produit ne répond plus, et aucune donnée hors archive
  ne se lit, même depuis une sauvegarde.
- **Sortie** : gate `destruction` vert.

## Phase D5 — Clôture
- **Faire** : écrire le **procès-verbal de destruction** (ce qui est détruit, ce qui est archivé,
  jusqu'à quand, par qui) ; inscrire au registre la **date de destruction de l'archive** et qui la
  rappellera ; clore le registre et la porte `exploitation`.
- **Sortie** : registre clos. À l'échéance de l'archive, le rappel ouvre un dernier arbitrage :
  détruire l'archive, et le prouver.

## À recaler sur le premier relevé
- La durée réelle entre D0 et D5.
- Si le gel en lecture seule suffit aux utilisateurs pour récupérer leurs données.
- Le nombre de détenteurs de la clé d'archive.
