---
titre: La roadmap par capacité
resume: Quatorze capacités, chacune prouvée, partielle ou absente dans la méthode, les trois kits et Sluis ; quatre horizons ouverts par des événements, pas par des dates.
sources: ROADMAP.md, KITS.md, skills/depot-cible-sluis.md
---
# La roadmap par capacité

Ce que Foyer, ses trois kits et Sluis **savent faire**, ce qui est **prouvé**, et ce qui vient ensuite.

Une case n'avance que **sur preuve** : un gate qui passe, ou une preuve datée.

---
## Des horizons, pas des dates

| Horizon | S'ouvre quand | Palier Sluis |
|---|---|---|
| **H0 · Fermer l'ouvert** | maintenant | 0 |
| **H1 · Premiers comptes réels** | un SaaS ouvre des comptes sur internet | 1 · Keycloak, passkeys |
| **H2 · Premier revenu** | un premier paiement | 2 · K3s, Flux, CNPG, OpenBao |
| **H3 · Croissance** | des clients engagés, puis une charge | 3 et 4 |

On ne construit pas avant que le déclencheur l'exige : c'est la logique des paliers de Sluis.

---
## Quatorze capacités

- **Construire** : C1 Concevoir · C2 Fabriquer et gates · C3 Contrat API et îlots
- **Protéger** : C4 Identité et accès · C5 Protection par personne et secrets · C10 Conformité
- **Livrer et héberger** : C6 Infogéré (phase L) · C7 Sluis (K3s par zone, k3d)
- **Faire vivre** : C8 Exploiter · C9 Cycle de vie des données
- **Outiller** : C11 Atelier · C12 Pilote et cockpit · C13 Agents et workflows · C14 Supports

Chaque issue ouverte porte une étiquette `capacité:` et un jalon d'horizon.

---
## Ce qui est prouvé

- **Méthode** : BMAD, cycle rouge / vert / bleu, gates, pilote et phase L, conformité CyFun.
- **Trois kits** : contrat API et îlots ; authentification et cloisonnement ; **déployés et prouvés chez l'hébergeur infogéré**.
- **kit-actix** : protection par personne, secrets SOPS / age / OpenBao, gate `k8s` sur k3d (en revue, PR #55).
- **Supports** : 29 decks sourcés.

---
## Ce qui manque partout

- **SBOM, scan et lint** dans les harnais des kits, alors qu'ils sont au plancher (#56).
- **Second facteur** : aucun kit ne l'a (#46, #47, #48).
- **Rolling et métriques** : seulement `/api/health` (#60).
- **Export et décommissionnement** : conçus, pas codés (#61).
- **Agents et workflows** : tout est à faire (#63).

---
## H0 · Fermer l'ouvert

**Décisions du PO, tranchées le 2026-11-29**

- Fusions : ADR k3d / K3s (Foyer #54, Sluis #116), kit-actix #55, la roadmap.
- ADR-002 à 007 de kit-actix et ADR-001 de fastapi et php : acceptés ; l'empreinte des jetons de php est alignée sur le HMAC de fastapi (#68).
- Sluis : PR #106 et #115 en revue ; le renouvellement de l'ADR-007 attend l'approbation Tier 1.

**Travail d'agent**

- #57 : fait. Le pod manquait de mémoire (256 Mi) ; sonde de vie sur `/api/health`.
- #41 : les créations par l'API et `revenir.sh` sont prouvées chez l'hébergeur ; reste la phase L sur un projet réel.
- #9 et #25 : le plancher rejoué, et `ci.sh` comme condition de sortie.

---
## H1 · Premiers comptes réels

- **Identité** : second facteur TOTP, codes de récupération, verrouillage et liens à usage unique (#46).
- **Gates** : SBOM, scan et lint dans les trois kits (#56).
- **Données** : export par personne et décommissionnement (#61).
- **Atelier** : un gate (#62).
- **Exploiter** : la porte `exploitation` recalée sur une vraie mise en production (#10).
- **Pilote** : les métriques de l'arbitre de promotion (#7), et l'UI Foyer derrière un second facteur.

---
## C8 et C10 · Réponse automatique à l'intrusion

Une faille applicative ou un reverse shell dans une image distroless : la chaîne répond **seule**, l'humain décide de l'irréversible.

- **Détecter** : Falco et Tetragon, sur des gestes qui n'ont rien à faire dans un distroless.
- **Isoler** : Tetragon coupe le réseau du conteneur et tue le processus fautif.
- **Geler** : l'API Checkpoint du kubelet fige le conteneur, mémoire comprise, sans y entrer ; preuves hachées, signées, chiffrées, hors grappe.
- **Signaler** : échéances NIS2, RGPD et assureur qui démarrent seules, formulaires préremplis ; un humain envoie en un clic.
- **Prouver** : runbooks et dossier de diligence maximale générés par la CI, post-mortem par incident.

D'abord la faisabilité sur le Kubernetes managé (Sluis ADR-050, Kongruenz axe S, #99).

---
## C13 · Agents et workflows

Des agents **dans les solutions générées**, exposés par des serveurs MCP. Une **bibliothèque native par kit** :

- **kit-fastapi** : LangChain et LangGraph.
- **kit-actix** : `rmcp` et `rig`.
- **kit-php** : `mcp/sdk` et LLPhant.

L'agent est un adaptateur : il passe par les ports, jamais par la base. Son gate d'évaluation tourne sur un **modèle simulé**.

Ordre : ADR et skill (#64), puis kit-fastapi (#65), puis les deux autres (#66).

---
## H2 et H3

**H2 · Premier revenu**

- Flux dans le gate `k8s`, avec un fichier de versions unique (#58).
- La protection par personne dans kit-fastapi et kit-php (#59).
- Gate `rolling`, métriques, traçabilité (#60).

**H3 · Croissance**

- Éclatement des zones et K3s à trois nœuds.
- Palier régulé (FAPI 2.0, SecNumCloud, HDS) si un client l'exige.
- Cockpit multi-instances et coopérative.

---
## Tenir la roadmap

- **Une PR qui change un état** met `ROADMAP.md` à jour dans le même commit.
- **« Écrit » n'est pas « prouvé »** : seul un gate vert ou une preuve datée fait avancer une case.
- **Une issue sans capacité** est à rattacher ou à fermer.

Ce qui ne converge pas sur le poste ne part pas en production : la règle des gates, étendue à la roadmap.
