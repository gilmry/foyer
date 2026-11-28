# Skill — Export des données (portabilité, réversibilité, effacement)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué aux **droits sur la donnée** pendant toute la vie du produit. L'outil qui objective est le **gate `export`** : un aller-retour qui prouve que le paquet remis se relit sans le produit et ne contient que ce qui a été demandé. Tenu par le persona [DPO](../personas/dpo.md), avec le [juriste contrats](../personas/juriste-contrats.md) pour la réversibilité. Séquence exécutable : `../pilote/journeys/export.md`.*

---

## Le trou qu'il ferme

Un produit sait souvent enregistrer des données, rarement les rendre. Quand une personne demande les siennes, ou qu'un client veut partir, l'export se fait à la main, en production, sous la pression d'une échéance : on remet trop, ou trop peu, et on n'en garde aucune preuve.

## Le cercle pour un export

- **Conception** — qualifier la demande : qui, pour quelles données, sur quelle base, avant quelle échéance. **L'identité se vérifie par le canal du produit**, jamais sur la foi d'un message.
- **Construction** — l'export passe par **le chemin du produit** (route authentifiée, script versionné et testé), dans un **format ouvert** : JSON et CSV, avec un manifeste et des empreintes.
- **Résultat** — un paquet, chiffré pour son seul destinataire.
- **Évaluation** — le **gate `export`** : relecture sans le produit, empreintes, périmètre exact (aucune donnée d'autrui), rechargement dans une instance vierge pour une réversibilité.
- **Amélioration** — une catégorie qu'on n'a pas su exporter devient une story ; le format est publié et versionné avec le schéma.

## Ce qui ne se négocie pas

- **On remet, on ne garde pas.** Foyer ne conserve aucun export : copie locale détruite après l'accusé de réception.
- **Une personne connectée n'exporte que ses propres données.** Un test `@security` le prouve.
- **Avec une protection par personne** (une clé par personne, effacement par destruction de la clé), on **exporte avant d'effacer** : après, il n'y a plus rien à rendre.
- **Refuser ou restreindre** une demande, ou effacer malgré une obligation de conservation, est un **point irréversible** : le DPO et le juriste tranchent, avec un avis qualifié.
- Les **délais légaux** de réponse sont fixés par le DPO pour chaque juridiction : `[à compléter]`. Le skill n'en invente aucun.

## Ce que l'agent fait, ce que l'humain fait

| L'agent | L'humain |
|---|---|
| qualifie, extrait par le chemin du produit, fait passer le gate, chiffre, prépare la remise | vérifie les cas d'identité douteux, tranche un refus ou une restriction, accuse réception |
