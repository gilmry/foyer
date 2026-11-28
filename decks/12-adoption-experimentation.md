---
titre: L'adoption et l'expérimentation, l'usage réel
resume: L'étage qui referme le cercle : RACE objective où le parcours décroche, RICE priorise, et un test A/B ne se fait que si le trafic le permet.
sources: skills/adoption.md, skills/experimentation.md
---
# L'adoption et l'expérimentation

L'outil qui objective : **l'usage réel**.

---
## Le cercle pour l'usage

1. **Conception** : l'**hypothèse d'adoption**, mesurable ; le **mode de diffusion** (communauté ou commerce).
2. **Construction** : instrumenter le parcours, collecter les issues.
3. **Résultat** : l'usage a lieu.
4. **Évaluation** : RACE objective où le parcours décroche ; les doléances qualifient le vécu ; une expérience prouve ce qu'un changement y fait.
5. **Amélioration** : RICE ou WSJF priorise, et seede le **point 0 de la capacité suivante**.

C'est ce temps qui **referme la spirale** : l'usage priorisé rouvre une conception.

---
## RACE, lu comme un entonnoir

| Étape | Communauté (ASBL, open source) | Commerce (SaaS, produit vendu) |
|---|---|---|
| **Reach** | l'audience touchée | l'audience, par canal |
| **Act** | la première interaction | la première interaction qualifiée |
| **Convert** | réinterprété en **Adopt** : l'usage réel et récurrent | le paiement ou le contrat signé, mesuré par la facturation |
| **Engage** | rétention, profondeur d'usage | rétention, renouvellement, recommandation |

On agit d'abord sur l'étape qui décroche le plus. Un client qui paie sans utiliser part au renouvellement : on suit aussi **Adopt** chez les payants.

---
## RICE : prioriser avec la force de la preuve

**RICE** = Reach × Impact × **Confidence** ÷ **Effort**

- *Reach* et *Impact* viennent de l'entonnoir.
- *Confidence* = la **force de la preuve** : 100 % pour un résultat d'expérience, 80 % pour des données d'usage mesurées, 50 % pour des doléances ou une intuition.
- *Effort* = l'estimation **en tours**, recalée par le CSI.

Au-dessus de la story : **WSJF** = coût du retard ÷ taille du job.

---
## L'expérience : un groupe témoin tiré au hasard

On ne compare pas « avant » et « après » : on compare **deux groupes exposés en même temps**, qui ne diffèrent que par le changement.

- L'**hypothèse falsifiable est écrite avant** : une métrique principale, des garde-fous, l'effet minimal utile (MDE), l'échantillon et la durée **calculés**, la règle de décision.
- Le changement est derrière un **interrupteur**, avec une affectation **stable** par utilisateur et un journal d'exposition.
- On évalue **à la date prévue seulement**, après avoir contrôlé le ratio d'échantillon.

---
## La règle de lucidité : le petit trafic

**n par groupe ≈ 16 × p(1 − p) ÷ MDE²**

Passer de 3 % à 4 % de conversion demande environ **4 700 visiteurs par groupe**.

Si ce n'est pas atteignable en environ quatre semaines :

1. tester un **changement plus gros** ;
2. **changer d'outil** : cinq entretiens ou tests d'usage filmés trouvent la plupart des blocages ;
3. **ne pas faire le test** : un A/B sous-dimensionné donne un faux sentiment de preuve.

Un test non concluant ne prouve pas l'absence d'effet.

---
## Ce qui invalide un test

- **Regarder avant la fin** et s'arrêter dès que « ça passe ».
- **Changer de métrique** en cours de route, ou la choisir après coup.
- **Tester plusieurs changements** dans une même variante.
- **Ignorer la nouveauté** : d'où au moins deux cycles hebdomadaires.

Et une seule expérience à la fois par parcours : deux se brouillent.

---
## Où on n'expérimente pas

- **API-first** : changer une réponse pour une partie des consommateurs casse leurs intégrations ; on versionne le contrat.
- **stateful** : une variante qui migre des données n'est pas réversible par un interrupteur ; elle suit la voie normale.
- **Altérité** : aucune variante ne dégrade le service, la sécurité ou l'accessibilité, aucun dark pattern ; consentement respecté. **Tester des prix** différents : l'humain valide, après avis juridique.
- **Déprécier une capacité adoptée** touche un tiers non consentant : l'humain valide.

---
## Ce que l'adoption dit de la capacité

Une capacité n'est **disponible** que si l'usage réel en valide la pertinence.

C'est la dernière condition, celle qu'un code « fini » ne prouve pas.

**Coût** : fort wall-clock (l'usage s'accumule dans le temps), quasi pas de tokens. Le coût caché d'une expérience est le **trafic** lui-même.
