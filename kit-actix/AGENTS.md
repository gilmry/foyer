# AGENTS.md — kit-actix (Rust hexagonal, full-stack)

Contrat agent du **kit de référence Foyer** en Rust. Archétype **stateful full-stack** ; domaine &
application en **Rust pur**, adaptateur HTTP **Actix**, persistance **sqlx CQRS** sur PostgreSQL ;
front îlots Astro/Svelte. Gates via Docker sur **images publiques**. Domaine d'exemple **Todo**.

**Marche direct après clone** : `bash docker/build.sh` puis `bash harness/ci.sh`.
Fait partie de la famille de kits Foyer — voir `../KITS.md`.

## Architecture et sa loi

```
Domain (pur)  →  Application (use-cases + ports)  →  Adapter (HTTP Actix / persistance sqlx)  →  Frontend (îlot)
```

- `src/domain/` — entité `Todo` (invariants dans `Todo::new`), règles, **ports** (`TodoRepository`
  async, `Clock`, `IdGenerator`), erreurs. **Rust pur (std)** : aucun actix, sqlx, serde, chrono,
  uuid, tokio (vérifié par le gate H1). Dispatch statique → pas d'`async-trait`.
- `src/application/` — `CreateTodo`, `ListTodos`, `ToggleTodo`, `DeleteTodo`, génériques sur le port.
  Ne dépend **que** du domaine.
- `src/adapter/` — `CqrsTodoRepository` (sqlx, lecture/écriture séparées), `RealClock`, `UuidGenerator`.
- `src/http/` — **deux adaptateurs HTTP interchangeables** (`TODO_HTTP`, voir plus bas) : routes →
  use-cases, erreurs domaine → codes HTTP (400/404), désérialisation stricte
  (`deny_unknown_fields`). Seule couche qui connaît Actix et Axum.
- `src/main.rs` (serveur) · `src/bin/migrate.rs` (outil de migration) · `src/bin/integration.rs` (gate integration).
- `frontend-todos/` — îlot Svelte ; **n'écrit jamais d'URL en dur**, passe par le client **typé**
  `frontend-todos/src/generated/api.ts` (généré depuis `openapi/todos.openapi.json`).

## Commandes (gates — noms stables, exit 0 = 🟢)

Aucun Rust local requis : tout via Docker, images **publiques** (`bash docker/build.sh` →
`todo-kit-rust:local` = rust:1.97.0-slim-bookworm, `todo-kit-visual:local` = node:22-bookworm + Chromium).
Volumes de cache cargo → compilations rapides après la première.

| Gate | Commande | Dépendance |
|---|---|---|
| `verify` (G1/G2/G3/H1/C1/R1/P1/K1 ; R1 : seconde barrière, chaque table à propriétaire sous politique de ligne forcée, lue dans les migrations par `harness/politique_de_ligne.py`, ADR-008 ; P1 : dans un projet dérivé (registre dont l'origine est écrite), aucune variable `TODO_*` du kit, `harness/residus_kit.py`, identique dans les trois kits, inopérante dans le kit ; python3 requis) | `bash harness/run-verify.sh` (fin lanceur de `harness/verify.sh`) | — |
| `plancher` (secrets par Gitleaks, SBOM CycloneDX back et front par Trivy, rattachés au commit ; SCA en rapport de jalon, non bloquant ; rapports dans `harness/rapports/plancher/`) | `bash harness/run-plancher.sh` | — (Docker ; réseau pour la base de Trivy) |
| `lint` (clippy (JSON de cargo) et, pour les îlots, ESLint avec eslint-plugin-svelte et typescript-eslint (SARIF, `harness/lint-front.sh`, configuration `frontend-todos/eslint.config.mjs`, foyer#85), **rapport d'exigence de jalon, non bloquant** ; `harness/rapports/lint/`) | `bash harness/run-lint.sh` | — |
| `sast` (Opengrep sans réseau, règles locales `harness/sast/*.yml` (SARIF) : `regles.yml` (Rust) sur `src/`, `front.yml` (identique à kit-fastapi) sur `frontend-todos/src` ; **plancher, échec fermé** (`harness/sast_verdict.py`, identique à kit-fastapi) : rouge sur tout constat absent de `harness/sast/acceptes.txt`, un tri périmé ou sans raison, une ligne au tri pour une règle `sans_exception`, une règle déclarée non chargée, une erreur d'Opengrep, un fichier du produit non analysé, un `.semgrepignore`, ou sans rapport ; `nosemgrep` désactivé ; `harness/rapports/sast/` ; raisons : `harness/sast/TRIAGE.md`) | `bash harness/run-sast.sh` (le gate lui-même : `bash harness/sast-autotest.sh`, témoins `harness/sast/temoins/`) | — |
| `contrat` (client `api.ts` = celui que le contrat génère, octet pour octet ; rouge aussi si le client n'est pas générable, s'il lui manque une opération du contrat (appel du transport, ou navigation pour les redirections OIDC) ou un schéma de sécurité ; arbre monté en lecture seule) | `bash harness/run-contract.sh` (le gate lui-même : `bash harness/front-autotest.sh`) | — |
| `unit`+`bdd` (domaine+application, protection par personne ; **le code tient le contrat** : `tests/contrat.rs`) | `bash harness/run-tests.sh` | — |
| `conformite` (Schemathesis joue le contrat contre le serveur réel : codes documentés, corps conformes, aucune 5xx ; `harness/rapports/conformite/`) | `bash harness/run-conformite.sh` | PostgreSQL (auto) |
| `integration` (sqlx CQRS **et** sea-orm, **login sans privilège**, seconde barrière comparée au catalogue et éprouvée par des requêtes sans filtre, ADR-008) | `bash harness/run-integration.sh` | PostgreSQL (auto) |
| `e2e` (serveur réel) | `bash harness/e2e-smoke.sh` (`TODO_HTTP=axum` pour le second adaptateur HTTP ; `TODO_PERSISTENCE=orm` pour sea-orm ; `E2E_BASE_URL=https://…` pour viser une adresse en service, sans Docker ; contre un hébergeur réel, ajouter `E2E_PROFIL=public` et ne faire qu'un passage) | PostgreSQL (auto) |
| `visuel` (goldens Chromium) | `bash harness/run-visual.sh` (`VISUAL_MODE=capture` pour régénérer) | PostgreSQL (auto) |
| `doc-vivante` (preuve de valeur, **bloquant** : dans `ci.sh`) | `bash harness/run-demo.sh` → `harness/demo/vitrine/` | PostgreSQL (auto) |
| `chiffrement` (port `Chiffreur`, foyer#28) | `bash harness/e2e-chiffrement.sh` | PostgreSQL + OpenBao dev (auto) |
| `oidc` (identité déléguée, Keycloak dev ; parcours complet sur les deux adaptateurs HTTP, actix puis axum) | `bash harness/e2e-oidc.sh` | PostgreSQL + Keycloak dev (auto) |
| `restauration-cle` (perte d'OpenBao, clé maîtresse SOPS/age du dépôt, ADR-002) | `bash harness/e2e-restauration-cle.sh` | OpenBao dev (auto) |
| `coffre-serveur` (OpenBao serveur, AppRole, exercice de compromission, ADR-002) | `bash harness/e2e-coffre-serveur.sh` | PostgreSQL + OpenBao serveur (auto) |
| `effacement` (nouveaux standards de bout en bout : rotation et `accounts rewrap`, droit à l'effacement, sauvegardes restaurées, reconstruction totale depuis une clé age, ADR-002) | `bash harness/e2e-effacement.sh` | PostgreSQL (deux bases) + OpenBao serveur (auto) |
| `k8s` (k3s jetable monté comme Sluis : CNPG et OpenBao raft par Helm, zones Kustomize, smoke HTTPS, réseau fermé, Pod Security, effacement, reconstruction totale depuis une clé age, ADR-004) | `bash harness/e2e-k8s.sh` (k3d, kubectl, kustomize, helm sur le poste). Sauté par `KIT_K8S=0 bash harness/ci.sh`, alors écrit « non joué » ; **obligatoire si le projet vise Sluis** | k3d (auto, détruit en fin) |
| `architecture` (sens des dépendances : domaine ← application ← adaptateurs, HTTP sans adaptateur concret, un test par cas d'usage ; cliquet sur les écarts hérités de `harness/architecture-ecarts.txt`) | `bash harness/run-architecture.sh` (fin lanceur de `harness/architecture.sh`) | — |
| `atelier` (l'atelier de retouche UX démarre : terminal à identifiants, socket Docker en lecture seule, Vite et `/api`, rechargement du front et du back, voyant rouge, arbitrage puis vert, hooks Stop et pre-commit qui tiennent l'architecture et le périmètre ; sur une copie jetable du kit, #62, #73) | `bash harness/e2e-atelier.sh`. Sauté par `KIT_ATELIER=0 bash harness/ci.sh`, alors écrit « non joué » | images de l'atelier, projet compose à lui (auto, détruit en fin) |
| `maquette` (la maquette cliquable démarre sans base ni back : l'îlot par Vite sur l'API simulée depuis le contrat et ses exemples, 404 hors contrat, session de maquette, voyant en arbitrage si le contrat change ; sur une copie jetable du kit) | `bash harness/e2e-maquette.sh`. Sauté avec `atelier` par `KIT_ATELIER=0` | image Prism épinglée, projet compose à lui (auto, détruit en fin) |
| `ui-foyer` (UI Foyer v0 : le journal refuse ce qui n'a pas sa forme, les hooks ne gardent que le nom d'une commande `/foyer-*`, le garde écarte les lignes piégées, la page affiche qui pilote en texte, le bouton « État » écrit `/foyer-status` dans le terminal et le soumet ; Chromium sur une copie jetable, agent shell, #78) | `bash harness/e2e-ui-foyer.sh`. Sauté avec `atelier` par `KIT_ATELIER=0` | image du gate visuel, projet compose à lui (auto, détruit en fin) |
| `deploiement` (répétition locale sur une cible jetable) | `bash harness/repeter-deploiement.sh` | PostgreSQL (auto) |
| `trace-sec` (chaque exigence `SEC-xxx` du modèle de menaces citée par un test, aucune citation inconnue ; exigences du kit `SEC-K01`…`SEC-K26` dans `docs/modele-de-menaces.md`, celles qu'aucun test ne peut porter motivées dans `docs/sec-hors-test.md` ; `TRACE_SEC_EXIGE` pour la story, `TRACE_SEC_COMPLET=1` avant promotion) | `bash harness/run-trace-sec.sh` | — |
| `mutants` (mutants **déclarés** dans `tests/mutants/catalogue.toml`, chacun tiré d'une exigence SEC-Kxx et rattaché à sa CWE, joués sur une copie par `cargo test` dans l'image du kit (ou `python3 -I` pour une sélection `.py`) ; rouge si la réalité diffère de la déclaration ; `MUTANTS_BASE=<commit>` ne joue que les fichiers changés ; décision `skills/ADR-mutants-declares.md` de Foyer ; environ 5 min) | `bash harness/run-mutants.sh` (le gate lui-même : `bash harness/mutants-autotest.sh`) | — |
| `mutation` (cargo-mutants, image `docker/mutants.Dockerfile`, sans réseau ; **plancher** : rouge sous le seuil de `harness/mutation/seuil.txt`, passe de référence rouge, ou sans rapport ; périmètre borné à `src/application/mod.rs`, environ 2 min (11 à froid) ; `MUTATION_FICHIERS='src/domain/** src/application/**'` au jalon, environ trois heures ; triage : `harness/mutation/TRIAGE.md`) | `bash harness/run-mutation.sh` | — |
| `fuzz` (Schemathesis depuis le contrat, sqlx CQRS **et** sea-orm, cible jetable sur réseau interne et base à elle ; **plancher** : rouge sur toute réponse 5xx ou panique de la cible (journal `réponse 5xx`), une persistance sans passage, ou sans rapport ; `harness/rapports/fuzz/` ; environ 4 min) | `bash harness/run-fuzz.sh` (`FUZZ_EXEMPLES`, `FUZZ_PERSISTANCES`) | Docker |
| `dast` (OWASP ZAP depuis le contrat, **actif par défaut, contre la cible jetable seulement** (`DAST_MODE=passif` pour un diagnostic) ; SARIF ; **plancher** : rouge sur une règle absente de `harness/dast/acceptes.txt`, sur une réponse 5xx ou une panique, quand aucune réponse n'est lue au journal d'accès de la cible (`harness/dast_verdict.py`, identique à kit-fastapi), ou sans rapport ; environ 6 min ; triage : `harness/dast/TRIAGE.md`) | `bash harness/run-dast.sh` (`DAST_PERSISTANCE=orm`) | Docker |
| **tous** | `bash harness/ci.sh` (`KIT_K8S=0`, `KIT_ATELIER=0` : sans ces gates) | PostgreSQL + OpenBao + Keycloak dev (auto) |

**Reconstruction totale** (OpenBao, base métier et coffre de clés perdus) : il suffit du dépôt (`secrets/cle-maitresse.sops.yaml` : clé maîtresse toutes versions et clé d'index), des deux sauvegardes (`pg_dump` métier, `pg_dump` des clés) et d'**une** clé age de secours. Sur un OpenBao neuf : `coffre-serveur.sh reconstruire`, `coffre-serveur.sh relever-version N`, `pg_restore` des deux bases, `accounts replay-journal`, puis report de `.secrets/openbao-app.env`. Les clés age ne sont jamais dans une sauvegarde (ADR-002, point 12 ; prouvé par `effacement`, étape 6).

Courriels aux nouveaux standards : chiffrés par personne et retrouvés par un index aveugle (`transit/hmac/<OPENBAO_CLE_INDEX>`, défaut `<OPENBAO_CLE>-index`). Rétrofit : `cle-maitresse.sh ajouter-index`, `coffre-serveur.sh importer`, puis `accounts protect-existing` (courriels, puis champs) (ADR-002, point 11).

Clés age des gates et du développement local : **temporaires** (`eval "$(harness/secrets/cles-temporaires.sh)"`, quatre identités jetables dans `.secrets/age-temporaire/`, jamais versionnées). Les outils refusent de chiffrer vers `secrets/` avec ces clés ; les quatre clés de production des détenteurs y seront posées au premier déploiement protégé (ADR-002, point 10).

Un seul test : `bash harness/run-tests.sh` puis `cargo test toggle` en local.

## Contrat — écrit en conception, tenu par le code (foyer#90)

`openapi/todos.openapi.json` **s'écrit en conception**, avant le code, avec un exemple par schéma
(la maquette les sert) ; il n'est **jamais régénéré** (`../skills/contrat-api.md`, élément 0).
Trois contrôles le tiennent :

1. **Annotation** — chaque route de `src/http/` porte `#[utoipa::path(...)]`, chaque DTO
   `ToSchema` ; `src/http/contrat.rs` assemble le spec généré.
2. **Forme** (`tests/contrat.rs`, gate `unit`) — le spec généré a la même forme que le fichier :
   chemins, verbes, paramètres, corps, codes, en-têtes, schémas, sécurité ; ni textes ni exemples.
   Toute route enregistrée dans `src/http/` est au contrat, sauf celles de
   `openapi/hors-contrat.txt` (avec leur raison), et toute route du contrat est servie.
3. **Réponses réelles** (gate `conformite`) — Schemathesis joue le contrat contre le serveur.

Un écart se corrige **dans le code**. Un changement de contrat se décide, s'écrit à la main dans le
fichier, se trace (ADR ou amendement du PRD), puis le code le rejoint. Une route nouvelle porte son
annotation et entre au contrat dans le même commit.

## Persistance — choix enfichable : CQRS sqlx ↔ ORM sea-orm

Deux adaptateurs du **même port** `TodoRepository`, prouvés interchangeables par le gate
`integration` (rejoué sur les deux) :

- `CqrsTodoRepository` (`src/adapter/mod.rs`) — SQL pur (sqlx), lecture (`query_*`) et écriture
  (`cmd_*`) séparées ; schéma par migrations up/down.
- `OrmTodoRepository` (`src/adapter/orm.rs`) — **sea-orm** : entité de persistance `todo_entity::Model`
  mappée au domaine pur (sea-orm ne fuit pas hors de l'adaptateur).

> Le serveur choisit l'adaptateur par `TODO_PERSISTENCE` (`cqrs` par défaut, ou `orm`) : un `enum`
> `RepoChoisi` derrière le même port, donc toujours du dispatch statique (pas d'`async-trait` ni de
> `dyn` dans le domaine). La permutabilité est prouvée par `integration`, par `e2e` rejoué sur les
> deux, et par `deploiement`.

## Adaptateur HTTP — choix enfichable : Actix ↔ Axum

Deux adaptateurs HTTP des **mêmes cas d'usage**, choisis au démarrage par `TODO_HTTP` (`actix` par
défaut, ou `axum`), comme FastAPI ↔ Starlette et API Platform ↔ vanilla dans les deux autres kits.
Domaine et application n'en savent rien.

- **Cœur neutre** : chaque route a une fonction `*_n` (`src/http/mod.rs`, `auth.rs`, `mesure.rs`)
  qui lit des entrées déjà extraites, appelle les cas d'usage et rend une `Reponse`
  (`src/http/reponse.rs` : statut, corps JSON, cookies, en-têtes ; correspondance des erreurs du
  domaine ; liste des en-têtes de sécurité). L'identité (jeton porteur, cookie de session, double
  soumission anti-falsification) est établie par le même `auth::resoudre`. Les deux adaptateurs
  servent donc les mêmes codes, corps, cookies et en-têtes, protection par personne comprise.
- **Actix** (`mod.rs`, `auth.rs`, `mesure.rs`) porte les annotations `#[utoipa::path]` : c'est de
  lui que le spec généré sort.
- **Axum** (`src/http/axum.rs`) : mêmes routes, corps limités à 16 Kio (413), en-têtes de sécurité
  et journal d'accès (une ligne par réponse, motif de route) par une enveloppe, front statique par `tower-http`, fichiers cachés
  jamais servis. Axum exige des futurs `Send` : les cas d'usage reçoivent donc l'horloge et le
  générateur d'identifiants par `&(dyn Clock + Sync)` et `&(dyn IdGenerator + Sync)`.
- **Preuves** : `tests/contrat.rs` exige que **chacun** des deux serve exactement les routes du
  contrat (C1) ; `ci.sh` rejoue `e2e`, `conformite`, `fuzz` et `dast` sur Axum (rapports
  `*-axum/`), et `e2e` vérifie au journal quel adaptateur a servi. Restent sur Actix seul dans
  `ci.sh` : `integration` (sans HTTP), `visuel`, `doc-vivante`, `chiffrement`, `oidc`, `effacement`,
  `k8s`, `deploiement`. `visuel` et `doc-vivante` se rejouent sur Axum en préfixant
  `TODO_HTTP=axum` ;
  `chiffrement`, `oidc`, `effacement`, `k8s` et `deploiement` démarrent leur serveur eux-mêmes et
  ne servent qu'Actix.

## Migrations — embarquées, tracées, jamais rejouées

Les fichiers restent `database/migrations/pending/NNNN_nom.up.sql` et `.down.sql`. Ils sont
**embarqués dans les binaires** à la compilation (`sqlx::migrate!`) et tracés dans la table
`_sqlx_migrations` (version, somme de contrôle, date) : une migration passée n'est pas rejouée, et
un fichier modifié après coup fait refuser la suite.

- `migrate up` · `migrate down` (annule la dernière) · `migrate status` — binaire `src/bin/migrate.rs`.
- Le serveur les applique à son démarrage **si** `TODO_MIGRER=1`. Les harnais partent d'une base
  vide et passent par là : plus aucun script n'exécute un fichier SQL à la main.
- **Une migration appliquée ne se modifie plus** : on en ajoute une nouvelle.

## Login sans privilège

Tous les gates se connectent avec `kit_actix_app`, propriétaire de sa base, **ni superutilisateur,
ni `BYPASSRLS`, ni créateur de rôles** : c'est ce que donne un PostgreSQL géré par un hébergeur. Le
gate `integration` échoue si le login est privilégié. Le superutilisateur de l'image ne sert qu'à
créer ce login (`harness/ensure-images.sh`).

## Configuration du serveur (tout par l'environnement)

| Variable | Rôle | Défaut |
|---|---|---|
| `DATABASE_URL` (ou `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`) | base PostgreSQL | **aucun** : sans elle, le serveur refuse de démarrer et nomme la variable |
| `HTTP_HOST`, `HTTP_PORT` | adresse d'écoute, IPv4 ou IPv6 | `127.0.0.1`, `8080` |
| `TODO_PERSISTENCE` | `cqrs` ou `orm` | `cqrs` |
| `TODO_HTTP` | adaptateur HTTP : `actix` ou `axum` (autre valeur : refus de démarrer, code 78) | `actix` |
| `PUBLIC_DIR` | dossier du front statique, le seul servi | `./public` |
| `TODO_MIGRER` | `1` : appliquer les migrations manquantes avant d'écouter | absent |
| `TODO_SECOND_FACTEUR` | second facteur (ADR-009) : `exige`, `facultatif` ou `suspendu` (autre valeur : refus de démarrer, code 78) ; sans effet sous `TODO_IDENTITE=oidc` (délégué au fournisseur) | `exige` |
| `TODO_MFA_KEY` | clé d'instance du second facteur, 64 caractères hexadécimaux (secret TOTP chiffré, empreintes des codes de récupération) ; **exigée** en identité interne hors `suspendu`, sinon refus de démarrer ; la perdre ferme tous les facteurs | **aucun** |
| `TODO_MFA_KEY_ANCIENNES` | anciennes clés encore lues après rotation, séparées par des virgules | vide |

**Second facteur** (ADR-009) : connexion en deux temps (`step` : `complete`, `mfa`, `enrolement`),
TOTP et dix codes de récupération, verrou commun aux mots de passe et aux codes, jeton porteur
seulement depuis une session de moins de cinq minutes. Remise à zéro d'un compte (facteur perdu) :
`accounts reset-second-factor <courriel>` (révoque aussi ses sessions et jetons). Les harnais se
connectent par `harness/connexion.py`. Exiger le facteur pour un rôle : crochet
`second_facteur_exige_pour` de `src/http/auth.rs`, instance réglée à `facultatif`.

Le serveur pose lui-même les en-têtes de sécurité sur toutes ses réponses (HSTS,
`X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`).

## Déploiement sur hébergement infogéré

Guide et scripts : [`deploiement/alwaysdata/`](deploiement/alwaysdata/README.md) (`construire.sh`,
`deployer.sh`, `revenir.sh`, `lancer.sh`). Le serveur de l'hébergeur ne compile rien : le binaire
sort de l'image du kit (Debian 12). Le gate `deploiement` répète tout le déploiement en local
avant d'y aller. Le pourquoi : `../skills/deploiement-heberge-infogere.md`.

- `deployer.sh <hôte ssh> <compte> <instance> <adresse publique>` — rejouable. Avec le jeton
  `ALWAYSDATA_TOKEN` (fichier `.env` du kit, ignoré par git, ou environnement), il crée d'abord
  ce qui manque chez l'hébergeur, après l'avoir annoncé : l'utilisateur de base
  `<compte>_<instance>`, la base du même nom, le site (retrouvé par son adresse). Il ne modifie
  ni ne supprime rien d'existant. Sans jeton, il s'arrête avant tout envoi si l'instance n'a
  jamais été préparée. Redémarrage par l'API, sur le site retrouvé par son adresse.
- `revenir.sh <hôte ssh> <compte> <instance> <adresse publique>` — retour arrière : remet la
  version précédente en service et redémarre ; rejoué, il annule le retour ; il ne joue ni ne
  défait aucune migration.
- Niveau de preuve : les créations par l'API et `revenir.sh` ne sont prouvés qu'en répétition
  locale, contre le faux serveur d'API ; non prouvé chez l'hébergeur (voir le guide).

Fichiers communs aux trois kits : `deploiement/alwaysdata/hebergeur.sh`, `hebergeur.py` (les
gestes auprès de l'API de l'hébergeur : lire l'état, créer ce qui manque, redémarrer) et
`harness/faux-hebergeur.py` (le faux serveur d'API de la répétition). **Ces trois fichiers sont
identiques dans `kit-actix`, `kit-fastapi` et `kit-php` : toute modification se reporte dans les
trois** (le gate `deploiement` le vérifie).

## Chiffrement par personne — port `Chiffreur` et module de mesure (foyer#28)

- **Port `Chiffreur`** (`src/domain/chiffrement.rs`), chiffrement par enveloppe : une clé de
  données par enregistrement, conservée seulement **enveloppée** ; les champs sont chiffrés en
  AES-256-GCM avec, comme données associées, l'identifiant et le nom du champ. Il **reste dans le
  kit** (mesure conservatoire d'ADR-044 de Sluis, point 4.5).
- **Adaptateurs** (`src/adapter/chiffrement.rs`) : `SansEffet` (`clair`), `Local` (clé maîtresse
  en mémoire, perdue au redémarrage), `OpenBao` (moteur `transit` : `datakey` pour engendrer,
  `decrypt` pour désenvelopper ; cache des clés désenveloppées, TTL réglable). Service de clés
  injoignable → `503`, **jamais** de champ servi en clair.
- **Module de mesure, désactivé par défaut** : fiche de personne (`/api/personnes`,
  `/api/mesure/compteurs`), montée seulement si `CHIFFREMENT=clair|local|openbao|openbao-cache`
  est posé. Table dans `database/mesure/`, hors du gabarit `migrations/pending/`. Hors du contrat
  OpenAPI. Variables : `OPENBAO_ADDR`, `OPENBAO_JETON`, `OPENBAO_CLE`, `CHIFFREMENT_CACHE_TTL_S`.
- **Limite du spike** : le harnais démarre OpenBao en **mode dev avec le jeton racine**. C'est
  réservé à la mesure ; la cible est un jeton court délivré à l'application (ADR-042 de Sluis,
  point 6). Index aveugles, rotation et effacement par destruction de clé : ADR-002, points 6 à 12.

## Socle et évolutions du kit

- Les fichiers de `socle.txt` appartiennent au kit : un projet dérivé **ne les modifie pas**. Ils
  sont remplacés en bloc à la mise à jour du kit. Un fichier qu'il faut changer sort de la liste
  par ADR du projet.
- `EVOLUTIONS.md` classe chaque changement du kit qui compte pour un projet dérivé : correctif de
  sécurité, amélioration facultative, changement cassant avec sa conduite. Une PR qui change le kit
  y ajoute son entrée dans le même commit.
- Le registre du projet note l'origine : `kit-<nom> @ <commit Foyer> (date)`
  (`pilote/ADR-evolution-des-kits.md` dans le dépôt Foyer).

## Dans l'atelier (retouche UX)

`bash atelier/lancer.sh` monte l'atelier : l'agent dans un terminal web, l'îlot servi par Vite en
rechargement à chaud, le back recompilé par `cargo watch`, les journaux, et une page de pilotage
sur `127.0.0.1:3000` qui montre l'application au format mobile. On y **retouche l'UX** d'un écran
qui a émergé du domaine (`../skills/retouche-ux.md`).

`bash atelier/lancer.sh --maquette` monte la **maquette cliquable** : le même atelier, sans base
ni back. `/api` est l'API simulée depuis `openapi/todos.openapi.json` (Prism) : chaque réponse est
un exemple du contrat, un chemin absent répond 404. On y construit et montre l'îlot avant que le
back existe ; il servira tel quel sur le vrai back. Elle est sans état (une création ne s'ajoute
pas à la liste), et le relais de Vite tient une seule session fictive, ouverte par une connexion
réussie. Le contrat vient de la conception : la maquette ne le change pas (même périmètre).

- **Périmètre** : l'îlot (`frontend-todos/` : composants, styles, libellés, enchaînement des
  écrans). Si la retouche demande de toucher `openapi/`, `src/domain/`, `src/application/` ou
  `database/migrations/`, **ne le fais pas** : écris une demande de changement de domaine (la
  phrase de l'utilisateur, l'écran, le changement de contrat pressenti, ce que l'îlot a déjà
  essayé) dans `docs/demandes-domaine/` (modèle : `MODELE.md`), et arrête-toi. Elle repart en
  conception. Ce périmètre est tenu, pas seulement dit : `bash harness/perimetre.sh` compare ces
  zones à leur empreinte d'entrée en session (posée par le service `garde`, effacée à chaque
  `lancer.sh`, montée en lecture seule pour l'agent) ; le voyant passe alors à **arbitrage**, la
  fin de tour est refusée, et le commit de ces fichiers aussi (`FOYER_ATELIER=1`).

- **Pilote Foyer (UI Foyer v0)** : la page montre le registre (porte, phase, arbitrages), qui
  pilote, sous quel rôle, avec quels skills, et le dernier statut des gates ; ses boutons écrivent
  `/foyer-status`, `/foyer-next` ou `/foyer-bascule` dans ton terminal. Le dépôt Foyer est monté en
  lecture seule sur `/foyer` : les commandes `.claude/commands/foyer-*.md` et les sous-agents
  `.claude/agents/foyer-*.md` de ce projet y renvoient. Tes hooks (`.claude/settings.json`)
  journalisent commandes, rôles et skills ; pour un événement que rien n'écrit (un arbitrage), lance
  `bash harness/evenement.sh <type> <nom> [statut]`. Jamais de texte libre dans le journal : la
  commande refuse ce qui n'a pas sa forme.
- **Voyant** : le service `garde` rejoue `bash harness/verify.sh`,
  `bash harness/architecture.sh` et `bash harness/perimetre.sh` à chaque sauvegarde et écrit leur verdict dans
  `atelier/etat/architecture.json`. Un rouge se corrige avant toute autre demande, même si l'écran
  marche.
- **Trois verrous, pas une consigne** : le voyant rouge (ou en arbitrage) se voit ; un tour de
  l'agent ne se termine pas en rouge ni hors du périmètre (hook `Stop` de `.claude/settings.json`, trois refus au plus, puis l'humain
  tranche) ; rien ne se committe en rouge, ni hors du périmètre depuis l'atelier (hook `pre-commit`, posé par `atelier/lancer.sh` quand
  le kit est la racine du dépôt). OpenCode n'a pas encore son équivalent du hook `Stop`.
- **Écarts hérités** : `harness/architecture-ecarts.txt` liste ceux qui existaient à la naissance
  de la règle. On en retire, on n'en ajoute jamais sans ADR.
- **Réseau sortant borné** (#74) : l'agent n'est que sur des réseaux internes ; sa seule sortie
  est le service `sortant` (tinyproxy), qui n'admet que les domaines de
  `atelier/sortant/liste-blanche.txt` (fournisseur du modèle, connexion `/login`, registre npm),
  en HTTPS sur 443. Un domaine refusé est écrit dans le journal du service. Ajouter un domaine est
  un choix de sécurité, dit dans le commit : le jeton du modèle est dans la mémoire de l'agent. Limites : le filtre
  porte sur le nom d'hôte, pas sur l'usage. `registry.npmjs.org` admet un `npm publish`, et
  `api.anthropic.com` un envoi vers un autre compte : l'exfiltration est **bornée**, pas
  impossible. OpenCode à travers le filtre n'est pas prouvé (d'autres domaines sont probables).
- **Données fictives uniquement** : les prompts partent chez le fournisseur du modèle.
- L'atelier ne livre rien : la mise en ligne passe par les gates et la phase L du pilote.
- `bash atelier/lancer.sh --nettoyer` rend le disque (volumes et images de l'atelier).

## Règles de l'agent
- Respecter l'ordre des couches ; jamais d'infra dans domaine/application (gate H1).
- Migrations `*.up.sql` + `*.down.sql` réversibles, SQL portable (pas de `SERIAL`) ; ne jamais modifier une migration déjà appliquée.
- Ne jamais régénérer le contrat depuis le code ; une route nouvelle porte `#[utoipa::path]` et entre au contrat dans le même commit.
- Regénérer `api.ts` après toute modif du contrat (`npm run gen:api`) ; ne pas l'éditer à la main.
- Un commit par étape ; mettre à jour le registre d'état du projet consommateur.
