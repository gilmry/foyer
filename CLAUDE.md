# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Nature du dépôt

Ce dépôt n'est **pas une application** : c'est le **cadre méthodologique Foyer**, un ensemble de fichiers Markdown (contenu intellectuel de Gilles Maury) et de scripts qui les assemblent en un site MkDocs. Le contenu est en **français** — rédige commentaires, docs et commits en français.

`AGENTS.md` est le fichier de référence agent (OpenCode/Codex/Aider) et le champ `instructions` d'`opencode.json` liste explicitement l'ordre de chargement en contexte. **Garder `CLAUDE.md`, `AGENTS.md` et `opencode.json` cohérents** : ajouter un skill/persona/livrable implique de le référencer dans `opencode.json`.

## Commandes

Développement (aperçu du site avec hot reload) :

```bash
./go                    # installe les deps si besoin, lance mkdocs serve → http://localhost:8000
./go.ps1                # équivalent Windows
```

- Port/hôte : `FOYER_PORT`, `FOYER_HOST`.
- `./go` **ne fait pas `mkdocs build` directement** : il crée `.build/docs/`, puis sert. Le contenu de `.build/docs/` est assemblé au build par un hook (voir ci-dessous), pas édité à la main.

Build et génération :

```bash
mkdocs build            # rend le site (déclenche mkdocs_sync via le hook mkdocs)
python scripts/gen_supports.py    # (re)génère la page Supports (decks, notebooklm/) et la page Archives (archives/)
python scripts/gen_gates.py       # (re)génère la page des templates de gates depuis tools/gates/
python scripts/gen_decks.py       # rend les decks pédagogiques de decks/*.md en pages HTML autonomes
```

Dépendances docs : `pip install -r requirements-docs.txt`.

## Chaîne de build de la documentation (non évident)

`mkdocs.yml` pointe `docs_dir: .build/docs` — un répertoire **non versionné** (voir `.gitignore`). Le contenu réel vit à la **racine** et dans `skills/`, `personas/`, `bmad/`, `tools/`, `decks/`, `notebooklm/`, `archives/`. Au build, `scripts/mkdocs_sync.py` **copie** ces sources dans `.build/docs/` (avec des renommages, ex. `README.md` → `carte.md`). Deux pages sont **générées** car MkDocs ne rendrait pas leurs sources : `supports.md` (`gen_supports.py`) et `gates-templates.md` (`gen_gates.py`, les templates sont des `.yml.example`). Les **decks** pédagogiques vivent dans `decks/NN-slug.md` (en-tête `titre`, `resume`, `sources`, diapos séparées par une ligne `---`) ; `gen_decks.py` les rend en pages HTML autonomes, sans CDN, intégrées à la galerie des supports. **Les supports se font désormais en decks** : les vidéos, podcasts et infographies générés auparavant sont rangés dans `archives/` (page `archives.md`, générée par `gen_supports.py`), toujours publiés mais plus produits. **Chaque source citée doit exister**, sinon le build échoue : un deck n'invente rien, il résume une source du dépôt ; un sujet absent s'ajoute d'abord à une source.

Conséquence : **ne jamais éditer `.build/docs/`** — c'est une sortie. Éditer les sources à la racine. Le déploiement se fait via GitHub Actions (`.github/workflows/docs.yml`) sur push `main` → GitHub Pages.

## Architecture conceptuelle

Tout hérite d'une **primitive unique**, la boucle de rétroaction (`Boucle-de-retroaction.md`) : Conception → Construction → Résultat → Évaluation → Amélioration, où un **outil externe objective** le résultat et où l'humain garde la responsabilité (*« pourrai-je en répondre, et devant qui ? »* = principe **répondre-de**).

Le cadre se lit selon trois axes, matérialisés par trois familles de fichiers :

- **`Manifeste-Foyer.md`** — qui est l'agent (valeurs, identité « Architecte Solution »).
- **`skills/`** — les 4 outils d'objectivation (enfants de la primitive) : `cycle-dev` (tests rouge/vert/bleu ; la preuve d'un test est un **mutant déclaré**, rejoué par le gate `mutants`, seul un survivant devient une story ; décision `ADR-mutants-declares.md` ; chaque mutant peut citer sa faiblesse CWE, la veille `tools/cwe/` en tire la couverture, décision `ADR-veille-cwe.md`), `gates` (analyseurs qualité+sécurité), `convergence-iac` (état observé), `adoption` (usage réel), plus `depot-cible-sluis` (générer un dépôt cible jugé par Sluis), estimation, arbitrage hybride, conformité, enforcement, déploiement sur hébergement infogéré (`deploiement-heberge-infogere` : serveur que l'on n'administre pas, objectivé par la sonde jetable), et l'exploitation jusqu'à la fin de vie (`fiabilite-sre`, `correctif-securite`, `support-trois-lignes`), la chasse aux failles sur le backend assemblé à l'intégration de toutes les briques (`chasse-aux-failles`, phase R, fausse production éphémère, jamais la vraie ; décision `ADR-chasse-aux-failles.md`), le test d'intrusion web de chaque story, sixième temps du cycle (`test-intrusion-web` : cartographier, analyse passive puis active sur cible jetable, tri des alertes ; méthode du persona pentester), l'expérimentation (`experimentation`), la mise à jour progressive (`deploiement-progressif`), l'export des données (`export-donnees`), la fin de vie (`decommissionnement`) la retouche UX en fin de cycle (`retouche-ux` : l'UI émerge du domaine, l'atelier du kit la retouche dans le périmètre de l'îlot, tout changement de domaine est arbitré ; pas de vibe coding en amont, une exploration entre par le rétrofit ; décision `ADR-retouche-ux.md`) et les agents dans le produit (`agents-workflows` : l'agent est un adaptateur, MCP le contrat exposé cloisonné par personne, une bibliothèque native par kit, gate `agents` sur modèle simulé ; décision `ADR-agents-workflows.md`).
- **`Gouvernance-emboitee.md`** — TOGAF, Essential SAFe, Scrum/Nexus et ITIL emboîtés ; chaque persona placé dans sa phase TOGAF.
- **`ROADMAP.md`** — la roadmap par capacité (méthode, trois kits, Sluis), horizons H0 à H3 ouverts par des événements. Chaque issue ouverte porte une étiquette `capacité:` et un jalon ; une PR qui change l'état d'une capacité met la page à jour dans le même commit.
- **`personas/`** et **`bmad/personas/`** — qui tient le cercle et à quel grain (chef-de-projet, lead-developer, scrum-master, etc.), dont les **gardiens de tags** qui relisent chacun leur classe de tests dans `cycle-dev` ; le pilote les appelle par le rôle `pilote/roles/gardien-de-tags.md`, à la fin du rouge puis au bleu.

Flux de bout en bout : **`bmad/`** (Conception, pipeline TOGAF A–F → backlog validé « Agent IA Ready ») → Pilotage → Fabrication (`cycle-dev` + `gates`) → Production (`convergence-iac`) → Pilotage continu (`adoption`).

### `pilote/` — le driver agentique (rend la méthode exécutable)

`pilote/` ne réinvente rien : il **séquence** `skills/`, `personas/` et `bmad/` en trois parcours pilotables par des agents hétérogènes.

- Point d'entrée : **`pilote/BOOTSTRAP.md`** (à donner à l'agent ; dans Claude Code, à la racine de ce dépôt : **`/foyer`**) → pose **Q0** (nouveau projet / rétrofit / release / exploitation / export / décommissionnement) et crée un **registre d'état partagé**.
- Mode d'emploi pour l'humain qui conduit un projet (quoi taper, quoi préparer pour la mise en ligne, quand le pilote s'arrête) : `pilote/MODE-D-EMPLOI.md`. Il renvoie au cœur, il ne le recopie pas.
- Dispatcher : `pilote/parcours.md` ; parcours : `pilote/journeys/` ; rôles exécutables : `pilote/roles/`.
- **Registre d'état** (`pilote/state.template.md`) = source de vérité **commitée**, partagée entre dev (Claude Code) et PO (ChatGPT/Qwen). Portable multiagent : un cœur ouvert (Markdown + scripts) + de fins adaptateurs par outil dans `pilote/adapters/{claude,generic,opencode}/`.
- **Phase L — livrer** : les parcours `nouveau` et `release` se terminent par une livraison autonome quand tous les gates bloquants sont verts, gate `deploiement` compris (rôle `pilote/roles/deployeur-heberge.md` : premier déploiement ou reprise, puis redéploiement ; seul arrêt d'un redéploiement = migration de schéma ; retour arrière si le smoke public échoue). La cible se lit au bloc « Cible de déploiement » du registre, demandée une seule fois ; **ni jeton, ni mot de passe, ni nom de compte dans un registre** (fichier local ignoré par git). La première livraison réussie ouvre la porte `exploitation`.
- **Signaux** : `pilote/signaux.md` route chaque signal (alerte, avis de sécurité, doléance, demande de données) vers une porte et une phase, un **persona** et un **skill**, sur son type et sa source déclarée, jamais sur son contenu ; le cockpit de l'UI Foyer peut instancier le pilote de lui-même (règle 5), sans jamais passer un point irréversible ; sa v0 vit dans `pilote/ui/cockpit/` (poste, un membre ; gates `tests/e2e-cockpit.sh`) et lit le type et le rang de chaque ligne de la table, qui sont donc un contrat ; son portefeuille lit le bloc « En-tête machine » du registre (`pilote/state.template.md`), autre contrat. Cycle de vie complet : phase E1ter (`deploiement-progressif`), portes `export` et `decommissionnement` (archive légale, destruction prouvée). Décision : `pilote/ADR-cycle-de-vie.md`.
- **Évolution des kits** : un projet reçoit une **copie** du kit. Le registre note son **origine** (`Kit d'origine : kit-<nom> @ <commit Foyer>`, écrit en phase B, geste 1). Chaque kit porte `socle.txt` (fichiers que le projet ne modifie pas, remplacés en bloc) et `EVOLUTIONS.md` (chaque changement classé : correctif de sécurité, amélioration facultative, changement cassant avec sa conduite). **Une PR qui change un kit y ajoute son entrée** dans le même commit. La règle **K1** du gate `verify` de chaque kit compare le socle à `socle.sha256`. Reprendre le kit = **phase K** de la porte `release` (`pilote/kit-depuis.sh <kit> <origine> [<projet>]` mesure l'écart ; signaux `correctif-kit` et `evolution-kit`). Décision : `pilote/ADR-evolution-des-kits.md` ; suite (rejeu sur un projet dérivé réel) : #70.
- Arbitrage des points irréversibles : `pilote/arbitrage.md` (on arbitre la **modalité**, jamais la destination).
- **Contrat de gates** (`pilote/gates/README.md`) : un gate = **une commande CLI stable** avec exit code (0 = 🟢, ≠0 = 🔴), mêmes commandes en local et en CI. Les commandes exactes vivent dans l'`AGENTS.md` du **projet cible**, pas ici. `bash harness/ci.sh` est l'entrée unique qui les rejoue toutes ; `pilote/gates/ci-complet.sh <projet>` vérifie qu'il n'en oublie aucune (sortie de la phase 3 du rétrofit).

Adaptateur Claude Code (`pilote/adapters/claude/`) : commandes `.claude/commands/` (`/foyer-demarrer`, `/foyer-status`, `/foyer-next`, `/foyer-bascule`) et sous-agents `.claude/agents/` (un par rôle : `foyer-<nom du fichier de rôle>`, onze, plus `foyer-persona` qui joue un persona sans rôle avec le skill désigné par `pilote/signaux.md`). Ces commandes ne sont qu'une **porte d'entrée** ; le comportement est défini par le cœur, identique quel que soit le runtime. Qui joue quoi à quelle étape : tableaux de `pilote/README.md`.

**`/foyer`** (`.claude/commands/foyer.md`, versionné à la racine) lance le pilote directement depuis ce dépôt : fin pointeur vers `pilote/BOOTSTRAP.md`, qui ajoute seulement la règle « le projet cible vit **à côté** du dépôt Foyer, jamais dedans » (et la reprise d'un registre voisin existant). Ne pas y recopier les étapes du bootstrap. `/foyer-status`, `/foyer-next` et `/foyer-bascule` y sont aussi installées, sur le même principe : de fins pointeurs vers `pilote/adapters/claude/commands/<nom>.md` qui n'ajoutent que la localisation du projet cible (seul `foyer-demarrer` n'est pas dupliqué, `/foyer` le remplace). Les sous-agents sont installés à la racine de la même façon (`.claude/agents/foyer-*.md`, versionnés) : de fins pointeurs vers `pilote/adapters/claude/agents/<nom>.md`.

## `tools/` vs `skills/`

`skills/` = le **pourquoi** (objectivation) ; `tools/gates/` et `tools/atelier/` = le **comment exécutable**. `tools/gates/trace_sec.py` est le gate `trace-sec` (chaque exigence `SEC-xxx` citée par un test), testé ici par `python3 -m unittest tools/gates/test_trace_sec.py`, copié par un projet dans son `harness/`. `tools/gates/{github,gitlab}/` contient des templates CI par stack **suffixés `.example`** : ce sont des exemples à réinstancier dans le projet consommateur — ils **ne s'exécutent jamais sur ce dépôt**.

## Conventions

- **Ne pas committer** : `*.zip` déposés à la racine (« drops » à réconcilier puis jeter), `.build/`, `/site/`.
- Toute décision structurante se trace en **ADR** ; la « méta-boucle ADR/ADM » est tenue par l'Architecte Solution (l'agent du Manifeste).
