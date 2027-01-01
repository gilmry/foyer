# Personas Phase 2-4 — qui tient le cercle, à quel grain

*Axe rôle/grain de la primitive (`../Boucle-de-retroaction.md`). Chacun **compose** des skills (`../skills/`) ; aucun ne les duplique. L'**architecte solution** n'a pas de fichier ici : c'est l'agent du `../Manifeste-Foyer.md`, qui tient la **méta-boucle ADR/ADM** (et qui, en conception, est l'Architecte de BMAD).*

## Invariants au grain (un persona, qui scale)
- [Chef de projet](chef-de-projet.md) — pilotage : WBS → Gantt → coût → cadre
- [CSI engineer](csi-engineer.md) — process & estimation (dogfooding)
- [Support engineer](support-engineer.md) — usage & doléances (RACE/RICE)
- [Estimateur de capacité & coût](estimateur-capacite-cout.md) — anticipation TCO+ROI+empreinte (FinOps)

## Gardiens de tags (relisent chacun leur classe de tests, `../skills/cycle-dev.md`)
- [Architecte sécurité](architecte-securite.md) — modèle de menaces, exigences `SEC-xxx` (`@security`, conception)
- [AppSec](appsec.md) — revue de code sécurisée (`@security`, bleu)
- [Testing engineer](testing-engineer.md) — pertinence des tests (`@negative`, `@edge`)
- [Pentester](pentester.md) — réfutation avant release *(conditionnel : produit exposé)*
- [Veilleur mutants](veilleur-mutants.md) — trace exigence → CWE → mutant, couverture calculée, survivants en stories (`tools/cwe/`)
- [Testeur exploratoire](testeur-exploratoire.md) — l'imprévu et l'UX *(conditionnel : full-stack)*

## Cadrage et conformité (phase A, et revus en exploitation)
- [Stratège produit-marché](stratege-produit-marche.md) — test de vérité du besoin, marché calculé par le bas
- [Chercheur UX](chercheur-ux.md) — l'expérience nourrit le domaine *(conditionnel : full-stack)*
- [DPO](dpo.md) — registre, analyse d'impact, sous-traitants
- [Veilleur réglementaire](veilleur-reglementaire.md) — textes applicables, fiche de conformité
- [Juriste contrats](juriste-contrats.md) — conditions, SLA dérivé du SLO, réversibilité *(conditionnel : produit vendu)*

## Exploitation (après la première mise en production)
- [Chef de fabrication](chef-de-fabrication.md) — fait tourner plusieurs agents, une machine et un module chacun
- [Relecteur de preuves](relecteur-de-preuves.md) — ouvre la sortie avant de croire « prouvé »
- [Lecteur neuf](lecteur-neuf.md) — rejoue une procédure avec le seul texte
- [Mainteneur sécurité](mainteneur-securite.md) — triage et correctif de sécurité en production

*Où chacun agit, phase TOGAF par phase : `../Gouvernance-emboitee.md`.*

## Conditionnels au barreau (activés selon l'échelle, décidée au Gantt)
- **Scrum** : [Scrum Master](scrum-master.md) · [Lead developer](lead-developer.md)
- **Runtime/ITIL** : [Platform engineer](platform-engineer.md)
- **Mode commerce** : [Growth engineer](growth-engineer.md) — acquisition & conversion (RACE commerce, A/B, RICE)
- **Nexus** : [Nexus Integration Team](nexus-integration-team.md)
- **SAFe** : [RTE](rte.md)

*Le barreau monte avec le parallélisme ; les invariants montent avec lui, les conditionnels s'activent. Tous : registre guidance — l'enforcement reste aux hooks/gates.*
