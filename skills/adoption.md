# Skill — Adoption (usage réel)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`. L'outil qui **objective** est l'**usage réel** : les doléances remontées par les issues + les signaux **RACE**. C'est l'étage qui **referme le cercle** sur une nouvelle capacité. Tenu par le persona support engineer et, en mode commerce, par le growth engineer.*

---

## Le cercle pour l'usage

- **Conception** — tu définis l'**hypothèse d'adoption** : ce que « adopté » veut dire pour cette capacité, de façon mesurable (pas une intention de vente — une adoption réelle). Tu déclares le **mode de diffusion** du produit : communauté ou commerce (ci-dessous).
- **Construction** — tu **instrumentes** les signaux (mesure du parcours, collecte des issues).
- **Résultat** — l'usage a lieu.
- **Évaluation** — **RACE objective** où le parcours décroche ; les **doléances** qualifient le vécu ; une **expérience** (`experimentation.md`) prouve ce qu'un changement y fait.
- **Amélioration** — **RICE / WSJF priorise** → alimente le **point 0 de la capacité suivante**.

Ce dernier temps **referme la spirale** : l'usage prioritisé rouvre une conception (BMAD), dont le point 0 est seedé par le CSI, dont la fabrication réalimente la télémétrie.

## Trois instruments

**RACE — objectiver l'usage**, lu comme un **entonnoir** : on mesure le taux de passage d'une étape à la suivante, et on agit d'abord sur l'étape qui décroche le plus. Le troisième temps dépend du **mode de diffusion** déclaré à la conception :

| Étape | Mode communauté (ASBL, open source) | Mode commerce (SaaS, produit vendu) |
|---|---|---|
| **Reach** | l'audience touchée | l'audience touchée, **par canal** (référencement, contenu, recommandation, démarchage) |
| **Act** | la première interaction | la première interaction qualifiée (inscription, essai, démo demandée) |
| **Convert** | réinterprété en **Adopt** : l'usage réel et récurrent *(par honnêteté : on ne « convertit » pas une communauté)* | **conversion réelle** : le paiement ou le contrat signé, mesuré par la facturation, pas par une intention |
| **Engage** | la rétention et la profondeur d'usage | la rétention, le renouvellement, la recommandation |

En mode commerce, une conversion sans usage n'est pas une adoption : un client qui paie sans utiliser part au renouvellement. On suit donc aussi **Adopt** chez les clients payants.

**Issues → doléances** : le support recueille, qualifie, et fait remonter le vécu utilisateur. C'est l'autre source d'Évaluation, qualitative.

**Expérience → preuve** : quand une étape décroche et qu'un changement est proposé, `experimentation.md` le teste contre un groupe témoin, si le trafic le permet. Sinon, il dit quel autre outil d'objectivation employer.

**RICE / WSJF — prioriser** ce qu'on en fait :
- **RICE** = Reach × Impact × **Confidence** ÷ **Effort**.
  - *Reach* et *Impact* ← l'entonnoir RACE (combien de personnes passent par l'étape visée, de combien on espère la déplacer).
  - *Confidence* ← **la force de la preuve** : 100 % pour un résultat d'expérience, 80 % pour des données d'usage mesurées, 50 % pour des doléances ou une intuition. Une Confidence à 100 % sans expérience est une affirmation, pas une mesure.
  - *Effort* ← l'**estimation en tours** de la primitive, recalée par le **CSI**.
- **WSJF** (variante SAFe, au-dessus de la story) = Coût du retard ÷ taille du job.

## Conditionnement par archétype

- **full-stack** — adoption mesurée au parcours UI (Reach→Engage par persona).
- **API-first** — adoption mesurée côté consommateurs (usage des endpoints, intégrations actives), pas UI.
- **stateless / stateful** — facette secondaire ici ; pertinent surtout via la fréquence et la profondeur d'usage.

## Lien TOGAF — la dernière condition de la capacité

Une capacité n'est **« disponible »** que si l'usage réel en valide la pertinence. Ce skill est l'instrument qui mesure cette dernière condition — celle qu'un code « fini » ne prouve pas.

## Point sensible — l'altérité

**Déprécier une capacité déjà adoptée** affecte un tiers non consentant (l'utilisateur). C'est un point où l'**altérité prime** (avant réversibilité, coût) : tu présentes le motif et l'impact usager, **l'humain valide**.

## Coût

Signaux d'adoption = **fort wall-clock** (l'usage réel s'accumule dans le temps), quasi pas de tokens. Asymétrie assumée : le coût est en observation, pas en génération.

---

*Registre guidance / trace. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
