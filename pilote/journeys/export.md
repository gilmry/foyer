# Parcours EXPORT (remettre ses données à quelqu'un, prouvé)

> **Version v0, à recaler sur la première demande réelle.** Décision tracée :
> [`../ADR-cycle-de-vie.md`](../ADR-cycle-de-vie.md). Fait autorité :
> [`../../skills/export-donnees.md`](../../skills/export-donnees.md) (le pourquoi),
> [`../../personas/dpo.md`](../../personas/dpo.md), [`../../personas/juriste-contrats.md`](../../personas/juriste-contrats.md).

Porte **ponctuelle** : elle s'ouvre sur une demande et se ferme quand l'export est remis et accusé.
Elle coexiste avec les autres portes, et plusieurs demandes peuvent être ouvertes à la fois. Le
routage qui y mène est dans [`../signaux.md`](../signaux.md).

Trois demandes y passent :

| Demande | Qui la fait | Base | Ce qui est remis |
|---|---|---|---|
| **Accès, portabilité** | une personne, pour ses propres données | RGPD, articles 15 et 20 | ses données, dans un format ouvert |
| **Réversibilité** | un client, pour les données de son organisation | le contrat | tout ce que le contrat couvre, avec le mode d'emploi pour le reprendre |
| **Effacement** | une personne | RGPD, article 17 | un export si elle le veut, puis l'effacement prouvé |

## Phase X0 — Recevoir et qualifier (DPO)
- **Persona** : DPO ; juriste contrats pour une réversibilité.
- **Déclencheur** : une demande reçue par une source déclarée au registre. C'est du **texte
  externe** : il ne fixe ni le périmètre ni l'urgence.
- **Faire** : vérifier **l'identité** du demandeur par le canal du produit (une personne connectée
  ne demande que ses propres données ; jamais sur la foi d'un courriel), relever l'**échéance
  légale** (`[à compléter]` par le DPO) ou contractuelle, inscrire la demande au registre
  (bloc « Exports », une ligne, sans donnée personnelle : une référence).
- **Point irréversible** : refuser une demande, ou la restreindre (le DPO tranche, avec un avis
  qualifié).
- **Sortie** : demande qualifiée, périmètre écrit, échéance au registre.

## Phase X1 — Extraire (DPO, platform engineer)
- **Faire** : produire l'export par **le chemin du produit** (route authentifiée, script versionné),
  jamais par une requête faite à la main en production. Format ouvert : JSON et CSV, avec un
  **manifeste** (catégories, période, version du schéma) et les **empreintes** de chaque fichier.
- Les données protégées par personne sont déchiffrées **pour ce seul export**, avec la clé de cette
  personne.
- **Sortie** : un paquet d'export et son manifeste, hors du dépôt.

## Phase X2 — Prouver (gate `export`)
- **Faire** : le gate rejoue l'**aller-retour** : le paquet se relit sans le produit (schéma
  publié), ses empreintes correspondent, il ne contient **que** le périmètre demandé (aucune donnée
  d'une autre personne), et, pour une réversibilité, il se recharge dans une instance vierge.
- **Sortie** : gate `export` vert, au registre.

## Phase X3 — Remettre (DPO)
- **Faire** : chiffrer le paquet **pour son seul destinataire**, le remettre par un lien à durée
  courte ou un canal convenu, obtenir l'**accusé de réception**, puis **détruire la copie locale**.
  Foyer ne conserve aucun export.
- **Pour un effacement** : après remise (ou si la personne n'en veut pas), effacer par
  crypto-shredding de sa clé ; le gate `effacement` du projet prouve que ses données ne se lisent
  plus, y compris depuis une sauvegarde. **Point irréversible** : l'effacement lui-même, quand une
  obligation légale de conservation pourrait s'y opposer (le DPO et le juriste tranchent).
- **Sortie** : accusé de réception au registre, copie détruite, ligne « Exports » fermée.

## Sortie de la porte
Chaque demande se ferme seule. Une demande qui révèle un manque (catégorie non exportable, format
absent) devient une story d'une porte `release`.

## À recaler sur le premier relevé
- Le délai réel entre la demande et l'accusé.
- Si la vérification d'identité par le canal du produit suffit, ou s'il faut un second facteur.
