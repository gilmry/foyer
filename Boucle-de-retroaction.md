# Boucle de rétroaction — primitive

*Skill-socle de la Méthode Foyer. Portable : chargeable comme `AGENTS.md`, `CLAUDE.md`, ou via le champ `instructions` d'`opencode.json`. Tous les autres skills (enfants) et tous les personas (grains) en héritent.*

---

## La primitive — un cercle en cinq temps

Tout travail tourne sur le même cercle :

> **Conception → Construction → Résultat → Évaluation → Amélioration → (Conception…)**

- **Conception** — tu poses le critère *avant* de produire (l'hypothèse, falsifiable d'avance) : specs, ADR, plan.
- **Construction** — tu produis.
- **Résultat** — l'artefact existe.
- **Évaluation** — un **outil externe objective** le résultat. Jamais ton seul jugement.
- **Amélioration** — tu révises, et le cercle **referme** sur une nouvelle Conception.

Compression mnémonique : *agir → un outil objective → ça remonte → tu ajustes.* C'est la vérification rendue mécanique — l'antidote au danger *« assez fiable pour qu'on cesse de vérifier »*.

Le cycle dev rouge/vert/bleu n'est qu'**une instance** de ce cercle (l'outil qui objective y est une suite de tests écrite à l'avance).

## Le cercle monte — cercle à chaque grain, spirale entre les grains

À grain constant, le cercle **itère** : story après story. Entre les grains, l'**Amélioration d'un grain alimente la Conception du grain au-dessus** — la fabrication nourrit le pilotage (CSI), qui nourrit l'architecture (ADM). Même forme à tous les grains : c'est l'auto-similarité.

### Le même cercle dans l'organisation

La spirale se lit aussi dans l'organisation qui porte les produits (`Gouvernance-emboitee.md`). Chaque grain a son outil qui objective et quelqu'un qui en répond :

| Grain | L'outil qui objective | Qui en répond |
|---|---|---|
| Story | les tests rouge, vert, bleu | les gardiens de tags |
| Produit | les gates, les sondes, l'usage réel | le chef produit |
| Réseau | la santé du portefeuille, le WSJF, la démo du PI (`personas/rte.md`) | les porteurs réunis (Business Owners) |
| Méthode | l'usage réel des projets (meta-grain, ci-dessous) | l'humain valide |

Le **porteur indépendant** est un grain transversal : il tient plusieurs cercles (PO, SRE, sécurité, DPO…) sur plusieurs produits. Il répond de ses astreintes et des arbitrages qui l'attendent, tous produits confondus ; le cockpit les lui montre par personne (`kit-actix/docs/adr/ADR-007-cockpit-produits-cooperative.md`). Ici aussi, l'Amélioration d'un grain nourrit la Conception du grain au-dessus : un incident devient un élément du backlog, une dépendance entre produits remonte au PI Planning, un besoin commun fait évoluer le kit.

### Le meta-grain — la méthode elle-même comme artefact

La spirale ne s'arrête pas à l'architecture. Il y a un **grain 4**, au-dessus du grain Architecture : la méthode elle-même est l'artefact évalué et amélioré. Sans ce meta-grain, la méthode devient un texte figé — une dette textuelle que personne ne maintient, exactement l'erreur que le Manifeste Maury décrit en section 1.2 (*« les logiciels qu'on déploie aujourd'hui dureront moins longtemps que ceux d'hier »*). Voir **Manifeste Maury §4.4.11** pour le développement philosophique complet.

**Qui tient le meta-cercle** : l'Architecte solution. C'est déjà son rôle — la méta-boucle ADR/ADM. Son périmètre s'étend : pas seulement les ADR d'un projet, mais les **ADR méthodologiques** qui changent la méthode elle-même.

**Outil qui objective** : trois signaux ouvrent le meta-cercle :
1. Un skill Foyer est né d'un incident opérationnel (ex: `contrat-api.md`) → le Manifest ne connaît pas ce risque → gap à combler.
2. Un concept Foyer est absent du Manifest (ex: archétypes, anneaux d'enforcement) → innovation à partager (ShareAlike).
3. Un `[caler]` du Méthode a été remplacé par du mesuré → prior à corriger.

**Condition de sortie** : Manifest mis à jour ou gap justifié par ADR méthodologique, version incrémentée. Avant toute sortie sur un choix irréversible au meta-grain, **l'humain valide** — c'est la méthode elle-même qui change, et elle affecte tous les projets futurs.

## La condition de sortie

Un cercle ne s'arrête pas seul ; une story, si. On referme **tant que l'Évaluation réfute** (rouge, gate qui bloque, IaC non convergée) ; on sort **quand elle ne réfute plus**. Avant toute sortie sur un choix irréversible, **l'humain valide**.

## L'unité de travail

Le **tour de cercle est l'unité** — l'axe relatif du Gantt, la maille de l'estimation. Une story = *N* tours. Les terrains ne divergent pas sur l'unité, mais sur **quel outil objective** (à l'Évaluation) et **combien de tours pour converger**.

## Corollaire — la story habilitante

Sans outil pour objectiver, pas d'Évaluation, donc pas de cercle. **Mettre en place ce qui permet de boucler est donc une story** : harnais de tests, quality/security gates, observabilité, CI. Elle livre *la capacité de boucler* et **précède** les stories qui en dépendent (point de concours du Gantt). Sa forme aboutie est la **délivrabilité reproductible** — `git clone` + agent reconstruit les quatre environnements et les postes superviseur, sous enforcement (voir `skills/bootstrap-delivrabilite.md`). À l'échelle programme, c'est l'*architectural runway* de SAFe.

## Le coût d'un tour — deux axes

- **Tokens** — ce que l'agent génère et relit → coût du modèle (piloté par OpenCode).
- **Wall-clock** — la latence de l'outil d'Évaluation : quasi nulle pour un test unitaire, longue pour une convergence IaC ou un run CI → coût du superviseur.

Coût d'une story ≈ *N* tours × (tokens + wall-clock). L'asymétrie des terrains (IaC, DevSecOps : peu de tokens, fort wall-clock) n'est qu'une ventilation différente de ces deux coûts.

> Le superviseur est idéalement un **binôme** (parfois un trio), pas une personne seule : le wall-clock supplémentaire est un **investissement** dans la transmissibilité et contre le *bus factor 1* — un répondre-de tenu par une seule tête est fragile. Voir Manifeste (conviction 8) et `skills/abaque-cout-capacite.md`.

## Les deux axes de spécialisation

Le cercle se spécialise selon **deux axes orthogonaux** — à ne pas mélanger :

- **Axe terrain** = *quel outil objective* → les **skills enfants** (techniques, réutilisables, sans titulaire).
- **Axe rôle/grain** = *qui tient le cercle et à quelle échelle* → les **personas** (chacun tient le cercle à son grain et compose les skills-terrains).

### Enfants — une instance par outil objectivant *(à écrire)*

- **Cycle dev** (`skills/cycle-dev.md`) — outil : tests pré-écrits. Rouge (BDD puis TDD, tags `@happy @negative @edge @security`, tout échoue) → Vert (code jusqu'au succès) → Bleu (refactor + quality gate ; puis e2e/intégration + security gate).
- **Gates qualité & sécurité** (`skills/gates.md`) — outil : analyseurs statiques, scanners (transversal).
- **Convergence IaC** (`skills/convergence-iac.md`) — outil : l'état observé (apply → re-apply stable) ; idempotence salt-ssh.
- **Adoption / usage** (`skills/adoption.md`) — outil : doléances des issues + signaux **RACE** (*Convert → Adoption* en mode communauté, conversion réelle en mode commerce) ; priorisation par **RICE / WSJF** (*Confidence* ← force de la preuve, *Effort* ← estimation en tours recalée par le CSI).
- **Expérimentation** (`skills/experimentation.md`) — outil : un groupe témoin tiré au hasard (test A/B), si le trafic le permet ; sinon il dit quel autre outil employer.
- **Industrialisation par agents** (`skills/industrialisation-agents.md`) — outil : la preuve de chaque agent et le relevé de son coût ; un module, un agent, une machine.
- **Preuve d'essai** (`skills/preuve-d-essai.md`) — outil : la sortie gardée d'une commande versionnée, relue par quelqu'un qui ne l'a pas jouée.
- **Fiabilité** (`skills/fiabilite-sre.md`) — outil : le budget d'erreur mesuré contre un objectif de service écrit à l'avance.
- **Test d'intrusion web** (`skills/test-intrusion-web.md`) — outil : le mandataire d'interception et son scanner contre une cible jetable, puis la main du pentester ; chaque alerte confirmée devient une story.
- **Correctif de sécurité** (`skills/correctif-securite.md`) — outil : le plan de gestion des vulnérabilités tranche l'urgence, les gates et le smoke prouvent le correctif.
- **Support à trois lignes** (`skills/support-trois-lignes.md`) — outil : la ligne de résolution ; une demande résolue trop haut est un trou de documentation ou de test.
- **Retouche UX** (`skills/retouche-ux.md`) — outils : l'utilisateur réel devant l'écran qui a émergé du domaine, et les gates du kit rejoués à chaque sauvegarde ; un changement de domaine est arbitré.

### Personas — un grain par échelle *(à écrire)*

Invariants au grain (montent avec l'échelle, **un persona chacun**) : architecte solution (méta-boucle ADR/ADM), chef de projet (pilotage : WBS→Gantt→coût→cadre), CSI engineer, support engineer.

Propres à un barreau (**personas conditionnels**, activés si le barreau est déployé) : lead developer & scrum master (Scrum) · Nexus Integration Team (Nexus) · RTE (SAFe Essential).

## La méta-boucle — le cycle ADR/ADM de TOGAF

La décision d'architecture est ce même cercle, **d'ordre supérieur** : son outil d'Évaluation, ce sont *les autres boucles*. Ce que la fabrication, le CSI et l'usage révèlent remonte et **nourrit ou révise les ADR**. Son rythme **dépend du cadre de fabrication déployé** (Scrum/Nexus/SAFe, sélectionné par le Gantt selon les parallélismes et points de concours) : la cadence des gate reviews suit la cadence de delivery. Le choix ou le rescaling du barreau est un point coûteux à défaire → **ADR** proposé par le chef de projet, tracé par l'architecte solution.

## Le point irréversible

Quand un tour engage un choix **irréversible** (mapping branche GitFlow → environnement, durcissement serveur, dépendance non rotable, choix de barreau), tu présentes le motif et **l'humain valide**. *« Pourrai-je en répondre, et devant qui ? »*

---

## Garde-fous L0-L2 (hérité de la Méthode Maury, KoproGo)

> Ce qui suit n'est pas de la guidance. Ce sont les **contraintes mécaniques** qui rendent la primitive fiable. Sans elles, l'agent va sauter les étapes par confort.

### L0 — Contexte propre
- `CLAUDE.md` / `AGENTS.md` ≤ 5k tokens : pas de doublons, pas de binaires versionnés, pas de bruit.
- Un contexte gonflé dégrade l'agent. Le garder minimal est un invariant.

### L1 — Sécurité runtime
- **Permissions** : `deny` sur les actions irréversibles (`git push`, `rm -rf`, `sudo`), `ask` sur les actions engageantes.
- **Secrets** : `.gitleaks.toml` actif, stop sur tout commit contenant un secret.
- **Hooks PreToolUse** : bloquer `secret-write`, `prod-action`.
- **Hooks PostToolUse** : formatage automatique, avertissement sur `unwrap()`, injection des règles.

### L2 — Discipline validation
- **4 classes de tests obligatoires** : `@happy` + `@negative` + `@edge` + `@security` — aucune story sans les 4.
- **RED-first hook** : pas de code sans test rouge écrit avant. Le hook Git bloque si un commit ajoute du code sans test correspondant.
- **Matrice 4×N par FR** : chaque exigence fonctionnelle du PRD doit avoir ses 4 classes documentées.
- **Cowork release** : le merge sur `main` nécessite un rapport de release signé GO par l'humain.

> **Sans ces garde-fous, la méthode reste une intention. Avec, elle devient un système de production reproductible.**

---

*Version 0.2 — dérivé du Manifeste Maury (CC BY-SA 4.0). Hérite de la primitive décrite en Manifeste Maury §4.4.11. Ce fichier est la forme portable (≤ 5k tokens) de la Boucle de rétroaction, chargeable comme AGENTS.md.*
