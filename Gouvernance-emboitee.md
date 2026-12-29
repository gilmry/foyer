# Gouvernance emboîtée — quatre cadres, chacun à son niveau

*Foyer n'invente pas de cadre : il en emboîte quatre, reconnus, et place chaque persona dans la phase où il agit. Hérite de `Boucle-de-retroaction.md` : chaque niveau est le même cercle, à un grain différent.*

---

## Les quatre niveaux

| Niveau | Cadre | Question à laquelle il répond | Qui décide |
|---|---|---|---|
| **Boussole** | TOGAF ADM | Quoi concevoir, dans quel ordre, avec quelles portes ? | l'architecte solution, sur le standard |
| **Réseau** | Essential SAFe | Comment aligner plusieurs produits et plusieurs porteurs ? | les porteurs réunis (Business Owners) |
| **Opérationnel** | Scrum, puis Nexus | Comment livrer de la valeur, sprint après sprint ? | le chef produit, sur son backlog |
| **Exploitation** | ITIL, avec les pratiques SRE | Comment faire tourner, soutenir, faire évoluer, jusqu'à la fin de vie ? | le pilote du produit |

Chaque décision se prend au niveau le plus proche du terrain et ne remonte que si elle touche plusieurs produits ou le standard. Le **veto d'altérité et de réversibilité** s'applique à tous les niveaux.

Le barreau Scrum → Nexus → SAFe monte avec le parallélisme réel, décidé au Gantt (`personas/chef-de-projet.md`) : Nexus quand trois à neuf équipes travaillent sur un même produit, Essential SAFe quand plusieurs produits partagent un rythme et des services.

## Les personas, phase par phase

| Phase TOGAF | Objet | Personas |
|---|---|---|
| Préliminaire | principes, grille de veto, registres | architecte solution (`Manifeste-Foyer.md`) |
| **A** — Vision | cadrage produit : besoin, marché, contraintes | Analyste BMAD, [stratège produit-marché](personas/stratege-produit-marche.md), [chercheur UX](personas/chercheur-ux.md), [DPO](personas/dpo.md), [veilleur réglementaire](personas/veilleur-reglementaire.md) |
| **B** — Métier | domaine, règles, parcours | Product Manager BMAD, chercheur UX, [testing engineer](personas/testing-engineer.md) (scénarios d'acceptation) |
| **C** — Systèmes d'information | données, contrat, menaces | Architecte BMAD, [architecte sécurité](personas/architecte-securite.md), DPO |
| **D** — Technologie | plateforme, hébergement | Architecte BMAD, architecte sécurité, [platform engineer](personas/platform-engineer.md) (objectif de service) |
| **E, F** — Solution et plan | neuf ou rétrofit, jalons, coût, contrats | [chef de projet](personas/chef-de-projet.md), [estimateur](personas/estimateur-capacite-cout.md), [juriste contrats](personas/juriste-contrats.md) |
| **G** — Implémentation | fabrication et validation | [lead developer](personas/lead-developer.md), [scrum master](personas/scrum-master.md), gardiens de tags ([AppSec](personas/appsec.md), testing engineer, [testeur exploratoire](personas/testeur-exploratoire.md)), [pentester](personas/pentester.md) |
| **H** — Changement | exploitation et évolution | platform engineer, [chef de fabrication](personas/chef-de-fabrication.md), [relecteur de preuves](personas/relecteur-de-preuves.md), [lecteur neuf](personas/lecteur-neuf.md), [mainteneur sécurité](personas/mainteneur-securite.md), [support engineer](personas/support-engineer.md), [growth engineer](personas/growth-engineer.md), [CSI engineer](personas/csi-engineer.md), DPO |
| Gestion des exigences | traçabilité continue | règles du domaine, exigences `SEC-xxx`, obligations réglementaires |

Découvrir une contrainte légale ou un faux besoin **après** l'architecture coûte cher : c'est pourquoi le marché, l'UX, le RGPD et la réglementation se traitent en phase **A**.

## ITIL : qui tient quelle pratique

| Pratique ITIL | Dans Foyer |
|---|---|
| Centre de services | première ligne de support (`skills/support-trois-lignes.md`) |
| Gestion des incidents et des problèmes | L2, L3, post-mortem (`skills/fiabilite-sre.md`) |
| Gestion des connaissances | *shift left* : chaque escalade produit une fiche ou un test E2E |
| Mise en production | séquence B du déployeur, déploiement réversible |
| Surveillance | objectif de service, budget d'erreur, alertes sur symptômes |
| Niveaux de service | SLO tenu, puis SLA dérivé (juriste contrats) |
| Changement d'urgence | correctif de sécurité (`skills/correctif-securite.md`) |
| Gestion des changements | une demande repart vers le backlog (Scrum) ou relance l'ADM (TOGAF) à la bonne phase |

## Les boucles entre niveaux

1. **Exploitation → produit** : un incident ou une demande devient un élément du backlog.
2. **Exploitation → conception** : un changement qui touche l'architecture relance l'ADM, à la bonne phase seulement.
3. **Produit → réseau** : une dépendance entre deux produits remonte à la planification commune.
4. **Réseau → standard** : un besoin commun à plusieurs produits fait évoluer le kit Foyer.
5. **Télémétrie → tous** : l'usage réel de chaque produit nourrit chaque niveau (dogfooding).

Ces boucles sont la spirale de la boucle de rétroaction lue dans l'organisation : story, produit, réseau, méthode, avec le porteur indépendant comme grain transversal (`Boucle-de-retroaction.md`, *Le même cercle dans l'organisation*).

La gouvernance n'est pas une hiérarchie : c'est un système de boucles, où l'information remonte quand c'est nécessaire, et seulement à ce moment-là.

## Pourquoi des standards communs

Quand plusieurs porteurs partagent les mêmes standards (domaine écrit au même endroit, contrat OpenAPI, tests tagués de la même façon, mêmes gates, documentation vivante), l'un peut reprendre le produit de l'autre sans tout réapprendre. Le **bus factor** d'un produit cesse d'être une seule personne. C'est la condition technique d'un réseau de porteurs ; ses règles humaines, juridiques et économiques ne relèvent pas de la méthode et se décident ailleurs.

---

*Registre guidance. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
