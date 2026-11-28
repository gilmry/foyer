# Skill — Décommissionnement (fin de vie, archivage légal, destruction prouvée)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué à la **fin du cycle de vie**. Deux outils objectivent : le **gate `restauration-archive`** (l'archive légale se rouvre avec sa seule clé, sur une machine vierge) et le **gate `destruction`** (plus rien ne répond, plus rien ne se lit hors de l'archive). Tenu par le [DPO](../personas/dpo.md), le [juriste contrats](../personas/juriste-contrats.md) et le [platform engineer](../personas/platform-engineer.md). Séquence exécutable : `../pilote/journeys/decommissionnement.md`.*

---

## Le trou qu'il ferme

Un produit qu'on arrête est souvent laissé tourner, ou supprimé d'un coup. Dans le premier cas il coûte et reste une surface d'attaque ; dans le second, on perd ce que la loi obligeait à garder, et on ne peut prouver ni ce qui a été détruit ni ce qui a été remis.

## Le cercle pour une fin de vie

- **Conception** — la date de fin (décidée par le PO), les préavis, la liste des données : à restituer, à archiver, à détruire.
- **Construction** — gel, restitution, archive scellée, destruction, dans **cet ordre**.
- **Résultat** — un produit éteint, une archive scellée, un procès-verbal.
- **Évaluation** — `restauration-archive` avant toute destruction, `destruction` après.
- **Amélioration** — ce qui a manqué (une donnée sans durée connue, un export absent) remonte dans les gabarits de conception : la fin de vie se prévoit dès la phase A.

## L'ordre, et pourquoi

Avec une **clé par personne**, détruire la clé efface la donnée, y compris dans les sauvegardes. C'est ce qui rend l'effacement réel ; c'est aussi ce qui rend une erreur d'ordre définitive. Donc :

1. **restituer** (exports remis) ;
2. **archiver** ce que la loi impose, sous une **clé d'archive** distincte des clés de production ;
3. **prouver** que l'archive se rouvre ;
4. **détruire** le reste.

L'archive ne contient **que** ce que la loi impose de garder, pour la durée qu'elle impose : la base entière avec ses clés n'est pas une archive, c'est une conservation sans base légale.

## Ce qui ne se négocie pas

- **Les durées** se fixent par catégorie, avec leur base légale, par le juriste et le DPO : `[à compléter]`. Le skill n'en invente aucune.
- **L'archive** : chiffrée, avec manifeste et empreintes horodatées, stockée hors de l'hébergeur du produit sur un stockage qui interdit modification et suppression avant l'échéance. Sa clé n'entre ni dans un registre, ni dans le dépôt ; ses détenteurs n'y sont pas nommés.
- **Deux points irréversibles**, toujours tranchés par le PO, jamais automatisés : **la date de fin** et **la destruction**.
- **Le DNS** est rendu par l'humain.
- **L'échéance de l'archive** est un rendez-vous écrit : à cette date, on détruit l'archive, et on le prouve.
