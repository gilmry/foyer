# Foyer Framework

This is a framework for AI agents in software development, derived from Gilles Maury's work on sustainable, responsible software development.

## Key Files

- `Manifeste-Foyer.md`: Identity and values of the agent (Architect Solution)
- `Methode-Foyer.md`: Operational method for agent work
- `Boucle-de-retroaction.md`: Core feedback loop
- `skills/`: Tools for objective evaluation (cycle-dev, gates, convergence-iac, adoption, deploiement-heberge-infogere, etc.)
- `personas/`: Roles that hold the feedback loop (chef-de-projet, scrum-master, lead-developer, etc.)
- `pilote/`: **Agentic driver** — makes the method executable by agents across heterogeneous tools.

## Pilote — driving the method with agents (start here)

To run a project with agents: **clone this repo, then hand `pilote/BOOTSTRAP.md` to an AI agent.**
It bootstraps, asks what you want to do — **Q0: new project / retrofit / release / operations / data export / decommissioning** — creates a
shared **state register**, and drives the journey. Portable *multiagent*: one open core (Markdown +
scripts), thin per-tool adapters. Devs run it on Claude Code, POs on ChatGPT/Qwen, both on the
**same committed state register**.

- Launcher: `pilote/BOOTSTRAP.md` (Claude Code, from this repo's root: `/foyer`) · Dispatcher: `pilote/parcours.md`
- User guide for the human driving a project (what to type, what to prepare before going live, when the driver stops): `pilote/MODE-D-EMPLOI.md`
- Shared state (PO↔dev source of truth): `pilote/state.template.md`
- Irreversible-point arbitration (modality, never destination): `pilote/arbitrage.md`
- Gate CLI contract (stable names, exit codes): `pilote/gates/README.md` ; `bash harness/ci.sh` replays all blocking gates, `pilote/gates/ci-complet.sh <project>` checks none is missing
- Adapters: `pilote/adapters/{claude,generic,opencode}/` — Claude Code gets one sub-agent per role
  of `pilote/roles/` plus `foyer-persona` for personas without a role (`pilote/adapters/claude/agents/`, installed at this repo's root in
  `.claude/agents/`); OpenCode and generic chats read the role files directly (announced gap).
- Delivery (**phase L**, end of the new-project and release journeys): when every blocking gate is
  green on the head, `deploiement` gate included, the pilote ships without being asked (role
  `pilote/roles/deployeur-heberge.md`), proves it with one public smoke run, and rolls back by
  itself if that proof fails. Only stop of a routine redeploy: a schema migration. The deployment
  target lives in the state register (asked once); no token, password or account name is ever
  committed. The first successful delivery opens the `exploitation` door.
- Incoming signals (alert, security advisory, user issue, data request, gate review) are routed by
  `pilote/signaux.md`: door and phase, **persona** to take on, **skill** to load. Routing uses the
  signal's type and declared source, never its content; an unknown signal goes to the PO. The Foyer
  UI cockpit can instantiate a pilote by itself on a signal; no automatic instance passes an
  irreversible point. Cockpit v0: `pilote/ui/cockpit/` (one workstation, one member); it reads the
  type and rank column of the routing table, so that column is a contract; its portfolio reads the
  « En-tête machine » block of each registre (`pilote/state.template.md`), another contract. Decision: `pilote/ADR-cycle-de-vie.md`.
- Full lifecycle: rolling release (`skills/deploiement-progressif.md`, phase E1ter), data export
  (`pilote/journeys/export.md`), decommissioning with legal archive and proven destruction
  (`pilote/journeys/decommissionnement.md`).
- Who plays what at which step (persona / skill → journey step → role): tables in `pilote/README.md`.

The pilote does not reinvent anything: it **sequences** the existing `skills/`, `personas/` and
`bmad/` into three journeys (plus the `exploitation`, `export` and `decommissionnement` doors) with a state register and arbitration
gates. See `pilote/README.md`.

## Workflow

1. **Conception (BMAD)** - Create backlog with validated "Agent IA Ready" stories
2. **Pilotage** - Project manager coordinates timeline, costs, and choice of methodology
3. **Fabrication** - Lead developer and scrum master execute cycle-dev with gates
4. **Production** - Platform engineer manages convergence-iac (a server you administer) or
   deploiement-heberge-infogere (managed hosting you do not administer)
5. **Pilotage continu** - CSI engineer refines estimates; Support engineer evaluates adoption
   and runs three-line support (support-trois-lignes); in commerce mode, Growth engineer runs
   the RACE funnel and A/B experiments (experimentation); Security maintainer patches
   production (correctif-securite); Platform engineer holds the error budget (fiabilite-sre)

Tag guardians review each test class at the end of red and at blue (cycle-dev): testing
engineer (`@negative`, `@edge`), security architect and AppSec (`@security`), product owner
(`@happy`); pentester (sixth step of each story: red, guardians, green, blue, guardians, pentester), bug bounty hunter (`chasseur-de-failles`: all
bricks assembled, blind, on an ephemeral fake production, never the real one, at integration, before going
live) and exploratory tester feed the shared backlog. A proof is a **declared
mutant** (`tests/mutants/catalogue.toml`, gate `mutants`), replayed on every CI; only a survivor
becomes a story. Decision: `skills/ADR-mutants-declares.md`.
A mutant may cite its CWE weakness (`cwe = [...]`); `python3 -I tools/cwe/veille.py statut <project>`
reports which applicable weaknesses a killed mutant proves. Decision: `skills/ADR-veille-cwe.md`.

## Agent Instructions

The framework encourages AI agents to:
- Generate code, but have humans validate
- Work in pairs or mobs to avoid single points of failure
- Focus on sobriety, durability, and transmissibility
- Emphasize the "répondre-de" principle: "Pourrai-je en répondre, et devant qui?"

## Core Principles

- All decisions should be traceable via ADRs (Architectural Decision Records)
- Gate reviews ensure architectural foundations remain solid
- Capacity-based milestones (not arbitrary dates)
- All choices should be justified and presented to humans
- Balance between efficiency and human responsibility

## Cost Considerations

- Tokens: 0.85 €/Mtok in, 2.55 €/Mtok out
- Wall-clock: S=0.5 j / M=0.75 j / L=1 j

## Repository Structure

This is a methodology repository for the Foyer framework. Key directories:
- `kit-php/`, `kit-fastapi/`, `kit-actix/` - **Kits de référence exécutables** (hexagonal + îlots,
  gates sur images Docker publiques). « Clone → `bash docker/build.sh` → `bash harness/ci.sh` »
  passe au vert. Chaque kit porte son propre `AGENTS.md`, un outil de migration tracé, et
  `deploiement/alwaysdata/` (script rejouable et guide ; gate `deploiement` = répétition locale
  sur une cible jetable). kit-php et kit-fastapi portent une authentification avec cloisonnement
  par propriétaire (`docs/adr/ADR-001-authentification.md`). Voir `KITS.md`.
  Each kit also carries `socle.txt` (files a derived project never edits, replaced as a block on a
  kit update) and `EVOLUTIONS.md` (every change classified: security fix, optional improvement,
  breaking change with its conduct). A PR that changes a kit adds its entry there. The state
  register records the kit's origin (`kit-<name> @ <Foyer commit>`). Rule K1 of each kit's
  `verify` checks the socle against `socle.sha256`. Taking up kit changes is phase K of the
  `release` door (`pilote/kit-depuis.sh` measures the gap; signals `correctif-kit` and
  `evolution-kit`). Decision: `pilote/ADR-evolution-des-kits.md`.
- `bmad/` - Conception phase (TOGAF pipeline)
- `skills/` - Objective evaluation tools (cycle-dev, gates, convergence-iac, adoption,
  experimentation, deploiement-heberge-infogere, fiabilite-sre, correctif-securite, test-intrusion-web (web penetration testing, story by story:
  map, passive then active scan against a throwaway target, triage, back to the backlog), chasse-aux-failles (blind bug hunt on the assembled backend,
  phase R; decision in `skills/ADR-chasse-aux-failles.md`),
  support-trois-lignes, retouche-ux (UX retouching at the end, inside the island; a domain change is arbitrated; an upstream exploration enters through the retrofit), agents-workflows: agents inside the product, the agent
  as an adapter, MCP as the exposed contract, one native library per kit, an `agents` gate on a
  simulated model; decision in `skills/ADR-agents-workflows.md`)
- `Gouvernance-emboitee.md` - TOGAF, Essential SAFe, Scrum/Nexus and ITIL nested; every persona
  placed in its TOGAF phase
- `ROADMAP.md` - roadmap by capability (method, the three kits, Sluis): proven, partial or absent,
  horizons H0 to H3 opened by events; every open issue carries a `capacité:` label and a milestone.
  A PR that changes a capability's state updates it in the same commit
- `tools/` - Executable counterpart to the skills. `tools/gates/`:
  the consolidated tool list (`ADR-outillage.md`), CI templates per stack, and `trace_sec.py`
  (gate `trace-sec`: every `SEC-xxx` requirement is cited by a test; a project copies it into its harness);
  `tools/atelier/`: the hardened prototyping workshop (agent + hot reload front/back).
  **Templates carry a `.example` suffix and never run on this repository** —
  they are examples to draw from, reinstantiated per consuming project.
- `personas/` - Roles that hold the feedback loop
- `docs/` - Generated documentation site
- `decks/` - Teaching decks (the current format for educational materials)
- `notebooklm/` - Simulator and pitch PDFs
- `archives/` - Archived media (videos, podcasts, infographics), still published on the Archives page but no longer produced
- `scripts/` - Generation scripts for documentation

## Commands

- Build documentation: `mkdocs build`
- Serve documentation locally: `mkdocs serve`
- Generate supports page: `python scripts/gen_supports.py`
- Generate gates templates page: `python scripts/gen_gates.py`
- Render teaching decks: `python scripts/gen_decks.py` (from `decks/NN-slug.md`; header `titre`/`resume`/`sources`, slides split by a `---` line; every cited source must exist or the build fails, a deck summarises repository sources and invents nothing)

## Special Notes

- The framework is designed to be portable across agent platforms (OpenCode, Claude, etc.)
- All decisions should be made with human oversight ("répondre-de" principle)
- The core feedback loop follows: Conception → Construction → Result → Evaluation → Improvement
- Documentation is built with MkDocs Material and deployed via GitHub Actions