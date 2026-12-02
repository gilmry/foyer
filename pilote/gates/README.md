# Contrat de gates — CLI stable, agnostique du runtime

> Un gate = **une commande à CLI stable** avec un **exit code** (0 = 🟢, ≠0 = 🔴). Les mêmes
> commandes tournent en local et en CI (DRY). Le rôle [`../roles/gate-runner.md`](../roles/gate-runner.md)
> les invoque dans l'ordre et lit l'exit code — jamais « à l'œil ».

Les commandes exactes vivent dans **l'`AGENTS.md` du projet cible**. Les tableaux ci-dessous sont
les **références** (kit Foyer + dogfood rétrofit stagesmed) à recopier/adapter.

## Registre générique (nom → moment → bloquant)

| Gate | Moment | Bloquant | Sens |
|---|---|---|---|
| `plancher` | phase 1 / avant tout code, puis à chaque build | **oui** | le plancher mécanique de [`../../skills/gates.md`](../../skills/gates.md) §Le plancher, **qui fait foi** : secrets · SBOM CycloneDX · vulnérabilités conteneur (si le projet livre une image) · migration réversible (archétype stateful) |
| `verify` | à chaque étape | **oui** | invariants structurels (pureté des couches, artefacts) |
| `contrat` | après couche Contrat | **oui** | spec OpenAPI ↔ client généré ↔ routes en phase (anti-drift) |
| `unit` | couche Domaine | **oui** | domaine pur |
| `integration` | couche Adaptateurs | **oui** | contrat HTTP (statuts, désérialisation stricte) |
| `bdd` | couche Application | **oui** | cas d'usage en langage métier |
| `trace-sec` | couche Application, puis avant promotion (`--complet`) | **oui** | chaque exigence `SEC-xxx` de la story est citée par un test, aucun test ne cite une exigence inconnue ; dans les trois kits : `bash harness/run-trace-sec.sh`, non joué tant que le projet n'a pas de conception ([`../../tools/gates/trace_sec.py`](../../tools/gates/trace_sec.py), [`../../skills/cycle-dev.md`](../../skills/cycle-dev.md) §Tracer `SEC-xxx`) |
| `e2e` | frontend D1 | **oui** | correctness du parcours de référence |
| `caracterisation` | rétrofit, chaque bascule | **oui** | comportement externe inchangé |
| `visuel` | bascule D2 | **oui à la bascule** | régression visuelle (goldens, tolérance) |
| `deploiement` | avant tout déploiement sur un hébergement infogéré, puis à chaque build | **oui** (si le projet se déploie ainsi) | **répétition locale** du déploiement : le vrai script joué deux fois sur une cible jetable qui ressemble à l'hébergeur (aucune migration rejouée, données et configuration intactes, version précédente gardée), puis `e2e` contre son adresse. Ne prouve pas l'hébergeur : la preuve réelle est `e2e` joué contre l'adresse publique (`../../skills/deploiement-heberge-infogere.md`) |
| `doc-vivante` | avec la fonctionnalité | non | preuve de valeur (galerie + vidéo) |
| `promotion` | avant toute promotion de branche (bascule, fusion vers la branche source de vérité, mise en production) | **oui** | la preuve est **complète** : plancher et tests verts sur le head ; quatre classes présentes **et exécutées** ; vitrine présente si la story touche un écran critique. Ne juge pas la valeur, vérifie qu'on peut la juger (`../roles/arbitre-de-promotion.md`) |

> `doc-vivante` reste non bloquant au fil de l'eau ; mais une branche sans vitrine est **inarbitrable**,
> et c'est le gate `promotion` qui le dit, au moment de promouvoir.

> **Une seule définition du plancher**, celle du skill. Ce tableau la référence au lieu de la
> recopier : la prochaine révision du skill ne doit pas rouvrir un écart ici.

## Exigence de jalon (rapport, pas gate)

Le second registre de [`../../skills/gates.md`](../../skills/gates.md). **Pas d'exit code bloquant** :
un rapport produit en CI, trié par l'humain en **gate review**, au seuil fixé par le niveau CyFun®
visé du registre (`../state.template.md`).

| Rapport | Format | Où il remonte |
|---|---|---|
| Qualité interne (lint, types, complexité, couverture) | sortie de l'outil | registre, section Gates, ligne `jalon` |
| SAST | SARIF | idem, findings triés en gate review |
| SCA (dépendances) | JSON de l'outil | idem, triage selon le plan de gestion des vulnérabilités |
| Licences, DAST, injection de prompt (si le produit embarque un LLM) | SARIF ou JSON | idem |

Les tests (`unit`, `bdd`, `integration`, `e2e`, `caracterisation`) **restent bloquants** : ce sont les
preuves du cycle de craft (`../../skills/cycle-dev.md`), pas des analyseurs. Un finding de jalon ne
bloque jamais un commit ; le bloquer le ferait contourner, pas corriger. Les rapports sont aussi des
preuves pour l'autoévaluation CyFun (`../../skills/conformite.md` §2ter et §2quater).

## Référence KIT (`foyer/kit-php/`, tout par Docker, aucun PHP local)

```
plancher          bash harness/run-plancher.sh       # secrets (Gitleaks), SBOM CycloneDX back et front (Trivy) ; SCA en rapport
verify            bash harness/run-verify.sh         # G1/G2/H1/C1/D1/K1
architecture      bash harness/run-architecture.sh   # sens des couches, un test par cas d'usage, cliquet
contrat           bash harness/run-contract.sh       # client typé api.ts à jour du contrat
unit + bdd        bash harness/run-phpunit.sh
integration       bash harness/run-integration.sh    # login sans privilège, migrations, cloisonnement
e2e               bash harness/e2e-smoke.sh ; bash harness/e2e-apiplatform.sh
visuel            bash harness/run-visual.sh         # goldens Chromium
deploiement       bash harness/repeter-deploiement.sh
lint              bash harness/run-lint.sh           # PHPStan, rapport de jalon, non bloquant
doc-vivante       bash harness/run-demo.sh           # non bloquant
ci (tous)         bash harness/ci.sh                 # vérifié complet par pilote/gates/ci-complet.sh
```

Les deux autres kits suivent les mêmes noms (`kit-*/AGENTS.md`). Le scan d'une **image** livrée
se joue là où l'image est construite (gate `k8s` de kit-actix) ; les gabarits CI sont dans
[`../../tools/gates/`](../../tools/gates/).

## Référence DOGFOOD RÉTROFIT (`stagesmed-retrofit-test/harness/`)

```
verify (plancher+stock)   docker run … php harness/verify.php      # G1/G2 + S1-S6 (+ H1 info)
ci (tous les gates)       bash harness/ci.sh
caractérisation           bash harness/run.sh                      # periods
                          bash harness/run-<périmètre>.sh          # students/medecins/auth/admin/doctor
régression visuelle       harness/visual/ (VISUAL_MODE=capture|compare, tolérance 0,5 %)
doc-vivante               bash harness/run-demo.sh [filtre]        # non bloquant → harness/demo/vitrine/
```

> Convention : tout nouveau projet expose ses gates sous ces mêmes **noms** dans son `AGENTS.md`,
> pour que le pilote soit rejouable à l'identique quel que soit le runtime.

> **Une entrée unique** : `bash harness/ci.sh` rejoue tous les gates bloquants, en local comme en
> CI hébergée. `bash pilote/gates/ci-complet.sh <projet>` vérifie, sans rien exécuter, qu'aucun
> gate du tableau de l'`AGENTS.md` n'y manque (sauf `doc-vivante` et ce qui se dit « hors
> `ci.sh` »). Condition de sortie de la phase 3 du rétrofit (#25) ; les trois kits la passent.
