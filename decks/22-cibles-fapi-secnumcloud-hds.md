---
titre: Cibles de conformité, FAPI 2.0, SecNumCloud et HDS
resume: Trois cibles sectorielles qui ne pèsent pas sur la même couche : le profil d'API, la qualification de l'hébergeur, la certification de santé.
sources: skills/conformite.md, skills/deploiement-heberge-infogere.md, pilote/roles/deployeur-heberge.md, personas/veilleur-reglementaire.md
---
# Cibles de conformité

FAPI 2.0, SecNumCloud, HDS : ce qu'elles exigent, qui les porte, comment Foyer les objective.

---
## Au-dessus du plancher commun

CyFun fixe le **plancher commun**. Certains produits ont en plus une **cible sectorielle**, imposée par leurs données ou par leur client.

| Cible | Nature | Couche qui la porte |
|---|---|---|
| **FAPI 2.0** | un **profil de sécurité** d'OAuth 2.0 | **Application** : serveur d'autorisation et API |
| **SecNumCloud** | une **qualification** de l'hébergeur (ANSSI) | **Plateforme** |
| **HDS** | une **certification** obligatoire de l'hébergeur de santé | **Plateforme**, et le contrat |

La première question : **quelle couche** ? Le produit seul ne peut porter que FAPI.

---
## Quand elles s'appliquent

- **FAPI 2.0** : une API qui donne accès à de l'argent ou à des données sensibles (finance ouverte, santé), ou un client qui l'exige.
- **SecNumCloud** : données sensibles d'une administration française, ou exigence contractuelle `[caler]` sur la doctrine en vigueur.
- **HDS** : le produit conserve des données de santé de patients en France.

Le cadre est belge, mais SecNumCloud et HDS sont **français** : ils s'appliquent dès qu'un client ou des patients sont en France. Le **veilleur réglementaire** les inscrit à la fiche de conformité, ou écrit pourquoi ils ne s'appliquent pas.

---
## FAPI 2.0 : ce que le profil exige

Version **finale** de l'OpenID Foundation, approuvée le 22 février 2025, après analyse formelle de sécurité.

| Exigence | Ce qu'elle empêche |
|---|---|
| **PAR** : la requête d'autorisation part du serveur | qu'elle soit lue ou modifiée dans le navigateur |
| **PKCE** obligatoire | l'interception du code d'autorisation |
| Jetons liés par **mTLS** ou **DPoP** | qu'un jeton volé serve sans la clé |
| Client authentifié par **mTLS** ou **`private_key_jwt`** | le secret partagé qui fuit |
| Pas de redirection ouverte | le détournement vers un site tiers |

Le profil *Message Signing* ajoute la signature quand la **non-répudiation** est exigée.

---
## FAPI 2.0 dans le cercle Foyer

1. **Phase A** : l'Architecte inscrit le profil au livrable Architecture (couche contrat), avec un **ADR**.
2. **Rouge** : chaque exigence devient un test **`@security`** : requête sans PAR refusée, jeton rejoué sans la clé refusé, client sans `private_key_jwt` refusé.
3. **Jalon** : la suite de conformité de l'OpenID Foundation comme outil externe, en gate à code de sortie `[caler]`.
4. **Ne pas écrire son serveur d'autorisation** : en choisir un dont la conformité FAPI 2.0 est attestée, et tester l'intégration. Une dépendance **assumée**, tracée.

---
## SecNumCloud : une qualification de l'hébergeur

Référentiel de l'ANSSI, **v3.2 du 8 mars 2022**.

- Des exigences de sécurité proches d'ISO 27001.
- La **protection contre le droit extra-européen** : siège dans l'Union, et des plafonds sur le capital et les droits de vote détenus hors de l'Union (**24 %** par une seule entité, **39 %** au total).

> Un produit **n'est pas** « SecNumCloud » : seule une offre d'hébergement est qualifiée.

---
## SecNumCloud dans le cercle Foyer

- **Choisir** une offre qualifiée, vérifiée sur la liste publiée par l'ANSSI, pas sur la plaquette.
- **Ne pas en sortir** : une sauvegarde, un journal, une forge, une supervision ou un LLM hors de l'offre rompt la promesse. La section *Données et flux* du livrable Architecture le montre.
- **Résider n'est pas être souverain** : un hébergement en France sur une offre non qualifiée n'est pas SecNumCloud.
- Un hébergement infogéré ou un déployeur non qualifié **ne répond pas** à la cible : choisir l'offre est un **point irréversible**, arbitré 🔴 avant toute donnée réelle.

---
## HDS : la certification de santé

Obligatoire en France pour héberger des données de santé à caractère personnel pour un tiers (Code de la santé publique, art. L.1111-8).

- **Référentiel 2.0** : arrêté du 26 avril 2024, Journal officiel du 16 mai 2024.
- La certification s'appuie sur une **ISO/IEC 27001:2022** de l'hébergeur.
- Les données sont **stockées dans l'Espace économique européen**, sous-traitants compris.
- La transition est **close depuis le 16 mai 2026** : un certificat valide atteste du référentiel 2.0. Une v2.1 est en préparation `[caler]`.

---
## HDS dans le cercle Foyer

La règle est déjà écrite pour l'hébergement infogéré :

> **Sans certification HDS relevée, jamais de donnée de santé.**

- Le **DPO** qualifie la donnée dès la phase A : une donnée de santé fait de HDS une cible, pas une option.
- L'hébergeur **et chacun de ses sous-traitants** qui touchent la donnée sont certifiés sur le bon périmètre `[caler]`.
- La **preuve** : le certificat en cours de validité, relu à chaque gate review.
- Passer à des données de santé réelles est un **point irréversible** : arbitrage 🔴.

---
## Ce que ces cibles ne changent pas

- Elles **s'ajoutent** au plancher et au niveau CyFun, elles ne les remplacent pas.
- Une offre SecNumCloud ou HDS **ne rend pas le code sûr**.
- Un serveur d'autorisation FAPI ne protège pas une API dont le **modèle d'autorisation** est faux.

Chaque cible se **nomme** à la fiche de conformité, avec sa couche et sa preuve ; ses écarts deviennent des **stories**.
