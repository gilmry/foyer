---
titre: Export des données et décommissionnement
resume: Rendre les données d'une personne ou d'un client, prouvé ; arrêter un produit dans l'ordre, archive légale prouvée avant toute destruction.
sources: skills/export-donnees.md, pilote/journeys/export.md, skills/decommissionnement.md, pilote/journeys/decommissionnement.md, pilote/ADR-cycle-de-vie.md
---
# Export et décommissionnement

Les droits sur la donnée, pendant toute la vie du produit, et jusqu'à sa fin.

---
## Le trou qu'ils ferment

- **Export** : un produit sait enregistrer, rarement rendre. Fait à la main en production, sous la pression d'une échéance, on remet trop ou trop peu, sans preuve.
- **Fin de vie** : un produit arrêté est souvent laissé tourner (il coûte et reste une surface d'attaque) ou supprimé d'un coup (on perd ce que la loi obligeait à garder).

---
## La porte `export` : trois demandes

| Demande | Qui | Base | Ce qui est remis |
|---|---|---|---|
| **Accès, portabilité** | une personne, pour ses données | RGPD, art. 15 et 20 | ses données, en format ouvert |
| **Réversibilité** | un client, pour son organisation | le contrat | tout ce que le contrat couvre, avec le mode d'emploi |
| **Effacement** | une personne | RGPD, art. 17 | un export si elle le veut, puis l'effacement prouvé |

Une porte **ponctuelle** : plusieurs demandes peuvent être ouvertes à la fois.

---
## X0 à X3

1. **Qualifier** (DPO) : l'identité se vérifie **par le canal du produit**, jamais sur la foi d'un courriel ; l'échéance légale est `[à compléter]` par le DPO.
2. **Extraire** par **le chemin du produit** (route authentifiée, script versionné), en JSON et CSV, avec manifeste et empreintes.
3. **Prouver** : le **gate `export`** relit le paquet sans le produit, vérifie les empreintes et le périmètre (aucune donnée d'autrui) ; pour une réversibilité, il le recharge dans une instance vierge.
4. **Remettre** : chiffré pour son seul destinataire, accusé de réception, puis **copie locale détruite**.

---
## Ce qui ne se négocie pas

- **On remet, on ne garde pas** : Foyer ne conserve aucun export.
- Une personne connectée **n'exporte que ses propres données** : un test `@security` le prouve.
- Avec une clé par personne, on **exporte avant d'effacer** : après, il n'y a plus rien à rendre.
- **Refuser ou restreindre** une demande, ou effacer malgré une obligation de conservation : point irréversible, tranché par le DPO et le juriste.
- Les délais légaux : `[à compléter]`. On n'en invente aucun.

---
## Le décommissionnement : l'ordre, et pourquoi

Avec une **clé par personne**, détruire la clé efface la donnée, sauvegardes comprises. Une erreur d'ordre est donc **définitive**.

1. **Restituer** (exports remis) ;
2. **archiver** ce que la loi impose, sous une **clé d'archive** distincte ;
3. **prouver** que l'archive se rouvre ;
4. **détruire** le reste.

> La base entière avec ses clés n'est pas une archive : c'est une conservation sans base légale.

---
## D0 à D5

| Phase | Ce qui se passe |
|---|---|
| **D0** Décision | le PO fixe **la date de fin** (arbitrage 🔴, ADR) ; plus aucune porte `release` |
| **D1** Gel | lecture seule, dernière sauvegarde **vérifiée par une restauration** |
| **D2** Restitution | une porte `export` par client, un export proposé à chaque personne |
| **D3** Archive légale | catégories, base légale, durée `[à compléter]` ; gate **`restauration-archive`** |
| **D4** Destruction | arbitrage 🔴 du PO ; crypto-shredding ; gate **`destruction`** |
| **D5** Clôture | procès-verbal ; la date de destruction de l'archive est inscrite |

---
## L'archive légale

- **Chiffrée** par une clé d'archive distincte des clés de production.
- **Manifeste** (catégories, base légale, durée, date de destruction prévue) et **empreintes horodatées**.
- Stockée **hors de l'hébergeur du produit**, sur un stockage qui interdit modification et suppression avant l'échéance.
- Sa clé n'entre **ni dans un registre, ni dans le dépôt** ; ses détenteurs n'y sont pas nommés.
- Gate `restauration-archive` : elle se rouvre **avec sa seule clé, sur une machine vierge**.

---
## Les points que l'agent ne tranche jamais

- **La date de fin.**
- **La destruction**, même avec tous les gates verts.
- **Le DNS**, rendu par l'humain.
- **L'échéance de l'archive**, un rendez-vous écrit : ce jour-là, on détruit l'archive et on le prouve.

C'est la seule porte qui **ferme les autres**. Aucun signal ne la déclenche : seulement la **décision écrite du PO**.
