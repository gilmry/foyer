# AGENTS.md — kit-fastapi (FastAPI hexagonal, full-stack)

Contrat agent du **kit de référence Foyer** en Python. Archétype **stateful full-stack** ;
front îlots Astro/Svelte ; gates via Docker sur **images publiques**. Domaine d'exemple **Todo**,
avec **comptes, identité et cloisonnement par propriétaire** — pour un nouveau projet, l'agent
remplace le périmètre `Todo` par le sien et garde l'identité.

**Marche direct après clone** : `bash docker/build.sh` puis `bash harness/ci.sh`.
Fait partie de la famille de kits Foyer — voir `../KITS.md`.
**Déployable sans conteneur** sur un hébergement infogéré : `deploiement/alwaysdata/README.md`.

## Architecture et sa loi

```
Domain (pur)  →  Application (use-cases + ports)  →  Adapter (HTTP / persistance)  →  Frontend (îlot)
```

- `app/domain/todo/` — entité `Todo` (invariants dans le constructeur, **porte son propriétaire
  `owner_id`**), `rules`, **ports** (`TodoRepository`, `Clock`, `IdGenerator`), exceptions.
- `app/domain/identity/` — `CurrentUser` (**le port d'identité**, même nom que dans les autres kits : objet-valeur résolu par la couche
  HTTP puis passé aux cas d'usage), `Account`, `AccessToken`, règles, exceptions, **ports**
  (`AccountRepository`, `PasswordHasher`, `TokenGenerator`, `TokenRepository`, `LoginAttempts`,
  `SecondFactorRepository`, `RecoveryCodeRepository`, `SecretBox`, `SecondFactorSecrets`).
- **Python pur** dans le domaine et l'application : aucun FastAPI, Pydantic, psycopg, SQLAlchemy,
  argon2 ni accès à l'environnement (vérifié par le gate H1).
- `app/application/todo/` — `CreateTodo`, `ListTodos`, `GetTodo`, `ToggleTodo`, `DeleteTodo` :
  `execute(current_user, …)`. `app/application/identity/` — `RegisterAccount`, `LogIn`,
  `ResolveIdentity`, `LogOut`, `GetAccount`, `IssueBearerToken`, `StartSecondFactorEnrolment`,
  `ConfirmSecondFactorEnrolment`, `VerifySecondFactor`. Ne dépendent **que** du domaine.
- `app/domain/protection/` — protection par personne (ADR-005) : ports `Chiffreur` et
  `CoffreDeCles`, service `Protecteur`, décorateurs `TodosProteges` (le titre chiffré sous la clé de
  son propriétaire) et `ComptesProteges` (le courriel chiffré, retrouvé par son index aveugle, au-dessus
  du port de stockage `AccountStore`). `app/application/protection/` — `EffacerPersonne`, `RenouvelerCles`,
  `ProtegerExistant`, `ReenvelopperCles`, `RejouerJournal`.
- `app/adapter/` — implémentations concrètes (voir « adaptateurs enfichables » ci-dessous) ;
  `app/adapter/factory.py` choisit la persistance.
- `app/http/` — `api.py` (**adaptateur FastAPI**, SEUL fichier qui connaît FastAPI, source du
  contrat), `starlette_app.py` (adaptateur Starlette), `common.py` (ce qu'ils partagent :
  résolution de l'identité, contrôle d'origine, cookie, exceptions → codes HTTP), `hardening.py`
  (en-têtes de sécurité et erreur 500 générique, autour des deux), `app.py` (point d'entrée ASGI).
- `app/migrate.py`, `app/accounts.py` — outils en ligne de commande (voir plus bas).
- `wsgi.py` — point d'entrée WSGI (uWSGI, par le pont `a2wsgi`) : montage B du déploiement.
- `frontend-todos/` — îlot Svelte ; **n'écrit jamais d'URL en dur**, passe par le client **typé**
  `frontend-todos/src/generated/api.ts` (issu de `openapi/todos.openapi.json`, lui-même dumpé de FastAPI).

## Identité et cloisonnement (ADR-001)

Décision et raisons : `docs/adr/ADR-001-authentification.md`. À retenir pour coder :

- **Deux mécanismes** : session par **cookie** pour le front (`POST /api/auth/login` ; cookie
  `__Host-todo_session`, `HttpOnly`, `Secure`, `SameSite=Strict` ; contrôle de l'en-tête `Origin`
  sur toute méthode non sûre) et **jeton porteur** pour les clients d'API
  (`POST /api/auth/token` **depuis une session de moins de 5 minutes**, jamais sur le seul mot de
  passe ; puis `Authorization: Bearer …`). Jetons **opaques**, conservés **hachés**
  (HMAC-SHA-256 avec la clé de l'instance), avec échéance, révoqués par `POST /api/auth/logout`.
- **Mots de passe** : Argon2id (`argon2-cffi`). Jamais en clair en base, dans un journal ou dans
  une réponse. Compte inconnu et mauvais mot de passe : même réponse. 5 échecs en 15 minutes
  pour un courriel → 429 (`Retry-After`), durée doublée à chaque échec, y compris sous des requêtes simultanées (essai réservé avant
  vérification, atomique par sujet).
- **Second facteur TOTP** (ADR-003, `docs/adr/ADR-003-second-facteur.md`) : le mot de passe seul
  n'ouvre qu'une **session partielle** de 10 minutes (cookie à part `__Host-todo_preauth`, réponse
  de login `step` = `mfa` ou `enrolement`), qui ne sert qu'à `POST /api/auth/second-factor/verify`
  (code TOTP ou code de récupération) ou à l'enrôlement (`/enrolment`, `/enrolment/confirm` : dix
  codes de récupération, montrés une fois). Secret chiffré AES-256-GCM (`TODO_MFA_KEY`), un pas
  TOTP ne sert qu'une fois. **Exigé de tous par défaut** ; un projet l'exige pour un rôle seulement
  en réglant `facultatif` et en redéfinissant `second_factor_required_for(account)` dans
  `app/http/common.py`. Verrouillage croissant partagé avec le mot de passe (5 échecs : 1 min,
  doublée, plafond 1 h, `Retry-After`).
- **Entrées bornées** : corps de 16 Kio au plus (413), longueur annoncée exigée (411) — le corps
  refusé est lu avant la réponse (1 Mio et 5 s au plus), sinon un frontal perd la réponse —,
  `application/json` exigé (422), texte non stockable (octet NUL, demi-codet isolé) refusé à la
  validation (400, 401 ou 404 selon la route) — jamais de 500 déclenchable par l'appelant.
- **Toute route des todos exige une identité** (401 sinon). Le propriétaire est l'identité de
  l'appelant, **jamais un champ de la requête** (champ inconnu → 422).
- **Le cloisonnement est dans le port** : `TodoRepository.find(owner_id, id)`,
  `find_all(owner_id)`, `save(owner_id, todo)`, `delete(owner_id, id)`. Un todo d'autrui et un
  identifiant inexistant donnent le **même 404**. Toute nouvelle entité suit le même modèle.
- **Seconde barrière en base** (ADR-004, `docs/adr/ADR-004-seconde-barriere-rls.md`) : la table
  `todos` est sous politique de ligne PostgreSQL **forcée** (`owner_id = todo_proprietaire()`,
  lecture et écriture), `TRUNCATE` y est refusé. Chaque méthode d'un dépôt des todos déclare
  d'abord le propriétaire de sa transaction (`set_config('todo.owner_id', …, true)`) : sans lui,
  la base ne rend rien. Toute nouvelle table à `owner_id` reçoit, dans sa migration, `ENABLE` +
  `FORCE ROW LEVEL SECURITY`, la même politique et le déclencheur `BEFORE TRUNCATE` (règle R1 de
  `verify`, `harness/politique_de_ligne.py`), et ses dépôts déclarent le propriétaire.
- **Protection par personne** (ADR-005, `docs/adr/ADR-005-protection-par-personne.md`) : sous
  `TODO_PROTECTION=par-personne`, chaque champ personnel est chiffré sous la clé de sa personne,
  rangée enveloppée par OpenBao (`transit`) dans un **coffre de clés**, base séparée ; service de
  clés injoignable → 503. **Effacement** : `DELETE /api/auth/me` (session, phrase « effacer mon
  compte ») détruit d'abord les clés, puis le compte. Sous `clair` (défaut), anciens standards.
  Le courriel est chiffré lui aussi et retrouvé par son **index aveugle** (HMAC sous la clé
  `<OPENBAO_CLE>-index`, qui ne quitte pas OpenBao ; migration `0006`) : tout s'efface
  avec la clé.
  Un champ personnel nouveau passe par le `Protecteur`, avec son contexte (`<objet>:<id>:<champ>`).
- **Identité déléguée** (ADR-006, `docs/adr/ADR-006-identite-deleguee.md`) : sous
  `TODO_IDENTITE=oidc`, `GET /api/auth/oidc/start` → fournisseur (code d'autorisation, PKCE S256,
  état en empreinte, nonce, dix minutes, usage unique, table `oidc_requests`) →
  `GET /api/auth/oidc/callback` → la même session qu'en mode interne. Jeton d'identité vérifié par
  joserfc (BSD-3-Clause ; clé publique du fournisseur, asymétrique seulement). Le compte délégué est
  désigné par (émetteur, sujet), sans mot de passe ni index : jamais rattaché par son courriel.
- **L'identité est résolue dans `app/http/common.py`**, puis passée aux cas d'usage : pas de
  `Depends`/`Security` dans l'application.
- **Aucun compte posé par migration.** `python -m app.accounts create <courriel>` (mot de passe
  sur l'entrée standard, ou tiré et affiché une fois) ; `revoke <courriel>` révoque les sessions
  et jetons d'un compte ; `reset-second-factor <courriel>` efface le second facteur et les codes
  de récupération d'un compte qui a perdu son téléphone (il réenrôle à la connexion suivante) ;
  `adopt <courriel>` rattache les todos antérieurs à la migration `0002`. Protection par
  personne : `erase <courriel>`, `protect-existing`, `renew-keys <courriel>`, `rewrap`,
  `replay-journal`, `purge-journal` (ADR-005 §4 à §7). OpenBao serveur, AppRole et clé maîtresse
  née dans le dépôt (SOPS, age) : `harness/secrets/` (`cle-maitresse.sh`, `coffre-serveur.sh`,
  `cles-temporaires.sh`), identique dans les trois kits (ADR-005 §11 à §13) ; les secrets locaux
  vivent dans `.secrets/`, ignoré par git.

### Variables d'environnement

| Variable | Rôle | Défaut |
|---|---|---|
| `DATABASE_URL`, ou `DB_HOST` `DB_PORT` `DB_NAME` `DB_USER` `DB_PASSWORD` | connexion PostgreSQL (les deux persistances) | — |
| `TODO_PERSISTENCE` | `cqrs` \| `orm` | `cqrs` |
| `TODO_HTTP` | `fastapi` \| `starlette` | `fastapi` |
| `TODO_ENV` | `production` \| `development` (cookie sans `Secure`, clé facultative) | `production` |
| `TODO_SECRET_KEY` | clé de l'instance, 32 caractères au moins ; **exigée hors développement** | — |
| `TODO_REGISTRATION` | `open` \| `closed` : route d'inscription | `closed` |
| `TODO_MFA_KEY` | clé du second facteur, 64 caractères hexadécimaux (`openssl rand -hex 32`), distincte de `TODO_SECRET_KEY` ; **exigée** sauf sous `suspendu` ; la perdre ferme tous les seconds facteurs | — |
| `TODO_MFA_KEY_ANCIENNES` | anciennes clés du second facteur, séparées par des virgules, lues seulement (rotation) | — |
| `TODO_SECOND_FACTEUR` | `exige` \| `facultatif` \| `suspendu` (incident : le mot de passe suffit, journalisé au démarrage) | `exige` |
| `TODO_PUBLIC_URL` | adresse publique (`https://hôte[:port]`) ; origine attendue des requêtes à cookie ; **exigée hors développement** | — |
| `TODO_SESSION_TTL`, `TODO_BEARER_TTL` | durées de vie, en secondes | 12 h, 30 jours |
| `TODO_SERVE_STATIC` | `0` : ne pas servir `public/` | `1` |
| `TODO_PROTECTION` | `clair` (anciens standards) \| `par-personne` (ADR-005) | `clair` |
| `CHIFFREMENT` | `clair` \| `local` (développement seulement, `CHIFFREMENT_CLE_LOCALE`, 64 hexadécimaux) \| `openbao` \| `openbao-cache` (`CHIFFREMENT_CACHE_TTL_S`, 1 à 300) | `openbao-cache` sous `par-personne` |
| `OPENBAO_ADDR`, `OPENBAO_CLE` | adresse d'OpenBao, clé `transit` | —, `kit-fastapi` |
| `OPENBAO_CLE_INDEX` | clé hmac de l'index aveugle du courriel | `<OPENBAO_CLE>-index` |
| `OPENBAO_ROLE_ID` + `OPENBAO_SECRET_ID` | accès AppRole de l'application (`OPENBAO_JETON` : mode dev seulement, jamais avec l'AppRole) | — |
| `CLES_DATABASE_URL` | le coffre de clés, base **séparée** de la base métier | — |
| `TODO_IDENTITE` | `interne` \| `oidc` (ADR-006 : connexion par le fournisseur OpenID Connect seulement ; mot de passe, inscription et second facteur répondent 403, `secondFactor: delegue` ; `TODO_MFA_KEY` non exigée) | `interne` |
| `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, `OIDC_REDIRECT_URI` | fournisseur et client confidentiel, **exigés sous `oidc`**, en `https://` hors développement | — |
| `OIDC_URL_INTERNE` | base par laquelle le serveur joint le fournisseur, si elle diffère de celle du navigateur | — |

## Adaptateurs enfichables (le cœur ne change jamais)

- **Persistance** — choix via `TODO_PERSISTENCE` :
  - `cqrs` (défaut) : `todo/cqrs_todo_repository.py`, `identity/cqrs_identity_store.py` — SQL pur
    (psycopg), séparation commandes/requêtes.
  - `orm` : `todo/orm_todo_repository.py`, `identity/orm_identity_store.py`, `orm_models.py` —
    **SQLAlchemy**.
  - Les deux implémentent les **mêmes ports** et lisent le **même schéma**, posé par les mêmes
    **migrations up/down SQL** (`database/migrations/`). Choix = point d'ADR
    (cf. `bmad/archetypes.md`), pas une question au PO (défaut annoncé, `pilote/defaults.md`).
- **HTTP** — choix via `TODO_HTTP` : `fastapi` (défaut, `app/http/api.py`) ou `starlette`
  (ASGI nu, `app/http/starlette_app.py`). Les deux délèguent aux **mêmes use-cases**, émettent
  le **même contrat** et portent la **même protection**. Point d'entrée : `app.http.app:app`.
  Tester : `TODO_HTTP=starlette bash harness/e2e-smoke.sh`.

## Agents et MCP (ADR-002, proposé)

- `app/application/agent/model.py` : le port « modèle » (pur). `app/adapter/mcp/todo_server.py` : le serveur MCP
  (SDK officiel), ouvert par le **jeton porteur** de la personne ; outils = cas d'usage (`lister_taches`,
  `creer_tache`, `basculer_tache`), jamais de suppression. `app/adapter/agent/graph.py` : le workflow LangGraph
  (liste d'outils, gestes irréversibles en proposition, plafond d'étapes, traces sans secret).
- Dépendances dans un **verrou séparé** (`requirements-agents.lock`) : jamais livrées par `construire.sh`.
- Gate `agents` sur **modèle simulé**, conteneur sans réseau. Aucun fournisseur réel n'est branché : c'est un
  point d'arbitrage (`pilote/arbitrage.md`).

## Commandes (gates — noms stables, exit 0 = 🟢)

Aucun Python local requis : tout via Docker, images **publiques** (`bash docker/build.sh`).
Tous les gates se connectent à PostgreSQL par un **login sans privilège** (`kit_fastapi_app`,
ni superutilisateur ni `BYPASSRLS`, propriétaire de sa base), celui d'une base gérée.

| Gate | Commande | Dépendance |
|---|---|---|
| `verify` (G1/G2/H1/C1/P1/R1/D1/K1 ; R1 : chaque table à propriétaire sous politique de ligne forcée, lue dans les migrations, ADR-004 ; P1 : dans un projet dérivé (registre Foyer dont l'origine est écrite), plus aucune variable `TODO_*`, inopérante dans le kit, `harness/residus_kit.py` ; C1 opération servie par opération servie, les opérations du contrat pas encore servies dans `harness/rapports/contrat/a-servir.txt`, bloquantes avec `CONTRAT_COMPLET=1`) | `bash harness/run-verify.sh` | — |
| `plancher` (secrets par Gitleaks, SBOM CycloneDX back et front par Trivy, rattachés au commit ; SCA en rapport de jalon, non bloquant ; rapports dans `harness/rapports/plancher/`) | `bash harness/run-plancher.sh` | — (Docker ; réseau pour la base de Trivy) |
| `lint` (ruff (SARIF) et, pour les îlots, ESLint avec eslint-plugin-svelte et typescript-eslint (SARIF, `harness/lint-front.sh`, configuration `frontend-todos/eslint.config.mjs`, foyer#85), **rapport d'exigence de jalon, non bloquant** ; `harness/rapports/lint/`) | `bash harness/run-lint.sh` | — |
| `dast` (OWASP ZAP depuis le contrat, cible jetable sur réseau interne ; **actif par défaut, contre la cible jetable seulement** (`DAST_MODE=passif` pour un diagnostic) ; SARIF ; **plancher** : rouge sur une règle absente de `harness/dast/acceptes.txt`, sur une réponse 5xx, sur un journal de la cible où aucune réponse n'est lisible (échec fermé, `harness/dast_verdict.py`), ou sans rapport ; environ 4 min par adaptateur, les deux dans `ci.sh` ; triage : `harness/dast/TRIAGE.md`) | `bash harness/run-dast.sh` | Docker |
| `fuzz` (Schemathesis depuis le contrat réduit aux opérations servies, FastAPI **et** Starlette, réseau interne et base jetable ; **plancher** : rouge sur toute erreur 500, un adaptateur sans passage, ou sans rapport ; `harness/rapports/fuzz/`) | `bash harness/run-fuzz.sh` | Docker |
| `mutation` (mutmut sur `app/domain` et `app/application`, sans réseau ; **plancher** : rouge sous le seuil de `harness/mutation/seuil.txt` ou sans rapport ; 35 s à 2 min 30 ; triage des survivants : `harness/mutation/TRIAGE.md`) | `bash harness/run-mutation.sh` | — |
| `sast` (Opengrep sans réseau, règles locales `harness/sast/*.yml` (SARIF) sur `app/` et `frontend-todos/src` ; **plancher, échec fermé** (`harness/sast_verdict.py`) : rouge sur tout constat absent de `harness/sast/acceptes.txt`, un tri périmé ou sans raison, une ligne au tri pour une règle `sans_exception`, une règle déclarée non chargée, une erreur d'Opengrep, un fichier du produit non analysé, un `.semgrepignore`, ou sans rapport ; `nosemgrep` désactivé ; `harness/rapports/sast/` ; raisons : `harness/sast/TRIAGE.md`) | `bash harness/run-sast.sh` (le gate lui-même : `bash harness/sast-autotest.sh`, témoins `harness/sast/temoins/`) | — |
| `architecture` (sens des dépendances entre couches, un test par cas d'usage, cliquet) | `bash harness/run-architecture.sh` | — |
| `contrat` (client `api.ts` = celui que le contrat génère, octet pour octet ; rouge aussi si le client n'est pas générable, s'il lui manque une opération du contrat ou un schéma de sécurité ; arbre monté en lecture seule) | `bash harness/run-contract.sh` (le gate lui-même : `bash harness/front-autotest.sh`) | — |
| `unit`+`bdd` (domaine, application, HTTP sur doubles) | `bash harness/run-pytest.sh` | — |
| `agents` (serveur MCP + workflow LangGraph sur modèle simulé, sans réseau ; ADR-002) | `bash harness/run-agents.sh` | — |
| `mutants` (mutants **déclarés** dans `tests/mutants/catalogue.toml`, chacun tiré d'une exigence SEC-xxx ou d'une règle suivie, joués sur une copie ; rouge si la réalité diffère de la déclaration ; `MUTANTS_BASE=<commit>` ne joue que les fichiers changés ; décision `skills/ADR-mutants-declares.md` de Foyer) | `bash harness/run-mutants.sh` (le gate lui-même : `bash harness/mutants-autotest.sh`) | — |
| `integration` (CQRS **et** ORM, migrations, cloisonnement, seconde barrière lue dans le schéma migré et éprouvée par des requêtes sans filtre) | `bash harness/run-integration.sh` | PostgreSQL (auto) |
| `e2e` (uvicorn réel ; parcours, identité, cloisonnement) | `bash harness/e2e-smoke.sh` | PostgreSQL (auto) |
| `visuel` (goldens Chromium) | `bash harness/run-visual.sh` (`VISUAL_MODE=capture` pour régénérer) | PostgreSQL (auto) |
| `deploiement` (répétition locale, 2 montages × 4 combinaisons) | `bash harness/repeter-deploiement.sh` | PostgreSQL (auto), ssh |
| `chiffrement` (protection par personne, ADR-005 : clair, local, openbao, openbao-cache ; rien en clair en base hors du témoin clair, ni titre, ni courriel (index aveugle) ; OpenBao arrêté → 503 sans donnée ; cache pendant son TTL puis 503) | `bash harness/e2e-chiffrement.sh` | PostgreSQL, OpenBao dev (auto) |
| `effacement` (OpenBao serveur, AppRole, deux bases ; chiffré seul, courriel compris ; second facteur de la personne effacée supprimé avec son compte ; rotation née dans le dépôt, `rewrap`, `relever-version`, enveloppe ancienne refusée même avec l'accès de l'application ; effacement journalisé sans donnée personnelle ; sauvegarde métier illisible, A ne se connecte plus ; sauvegarde du coffre corrigée par `replay-journal` ; perte totale reconstruite depuis les sauvegardes, le dépôt et une seule clé age, ADR-005 §13) | `bash harness/e2e-effacement.sh` | PostgreSQL, OpenBao serveur, image `todo-kit-secrets:local` (auto) |
| `coffre-serveur` (OpenBao serveur scellé, amorcé depuis le dépôt ; AppRole de moindre privilège ; jeton expiré, reconnexion seule ; accès coupé → 503 dès la requête suivante, nouvel accès ; redémarrage scellé → 503, descellé → relu ; aucun secret dans les journaux ; ADR-005 §11 ; témoin : `TEMOIN_ROUGE=1`, cache de clés, doit rougir) | `bash harness/e2e-coffre-serveur.sh` | PostgreSQL, OpenBao serveur, image `todo-kit-secrets:local` (auto) |
| `restauration-cle` (clé maîtresse née dans le dépôt, SOPS pour deux détenteurs age ; OpenBao perdu, tout se rouvre ; rotation dans le dépôt ; identité de secours par phrase de passe ; refus : une seule clé age, clé née hors dépôt, secret en clair ; ADR-005 §12 ; clés age temporaires) | `bash harness/e2e-restauration-cle.sh` | OpenBao dev, image `todo-kit-secrets:local` (auto) |
| `oidc` (identité déléguée, ADR-006 : Keycloak de dev, royaume et secrets tirés à chaque passage, FastAPI **et** Starlette ; code + PKCE S256, session locale, retour rejoué, état forgé, courriel non vérifié, aucun rattachement par courriel à un compte interne, routes du mot de passe et du second facteur à 403, `secondFactor: delegue`, fin de session chez le fournisseur ; fournisseur suspendu : retour → `#connexion-indisponible`, départ d'un processus neuf → 503 ; aucun secret en base ni au journal ; écran de connexion déléguée de l'îlot joué dans Chromium, `harness/visual/oidc.mjs`, captures dans `harness/rapports/oidc/`) | `bash harness/e2e-oidc.sh` | PostgreSQL + Keycloak dev + image `todo-kit-visual:local` (auto) |
| `k8s` (k3s jetable monté comme Sluis, ADR-007 : CNPG et OpenBao raft par Helm, zones Kustomize, image distroless Python non-root scannée par Trivy sans exception, seconde barrière vérifiée sous CNPG (login ni superutilisateur ni `BYPASSRLS`, politique forcée, rien sans propriétaire), smoke HTTPS avec second facteur, réseau fermé, Pod Security, effacement, reconstruction totale depuis une clé age) | `bash harness/e2e-k8s.sh` (k3d, kubectl, helm, jq sur le poste). Sauté par `KIT_K8S=0 bash harness/ci.sh`, alors écrit « non joué » ; **obligatoire si le projet vise Sluis** | k3d (auto, détruit en fin) |
| `doc-vivante` (preuve de valeur ; **bloquant**, dans `ci.sh`) | `bash harness/run-demo.sh` → `harness/demo/vitrine/` | PostgreSQL (auto) |
| `maquette` (chaque réponse de succès du contrat a son exemple, `harness/exemples_contrat.py`, témoin : un contrat sans exemple est refusé ; la maquette cliquable démarre sans base ni back : l'îlot par Vite sur l'API simulée depuis le contrat et ses exemples, 404 hors contrat, 422 déclaré sur un corps invalide, session de maquette en deux temps (mot de passe, puis code), voyant en arbitrage si le contrat change ; sur une copie jetable du kit) | `bash harness/e2e-maquette.sh` | Docker (image Prism épinglée, projet compose à lui, détruit en fin) |
| `atelier` (l'atelier de retouche UX démarre, recharge, garde l'architecture et le périmètre) | `bash harness/e2e-atelier.sh` | Docker ; hors `ci.sh` |
| `trace-sec` (chaque exigence du kit, `SEC-Kxx` dans `docs/modele-de-menaces.md`, et du projet, `SEC-xxx` dans `docs/conception/04-architecture.md`, citée par un test ; aucune citation inconnue ; `TRACE_SEC_EXIGE` pour la story, `TRACE_SEC_COMPLET=1` avant promotion ; dispenses motivées : `docs/sec-hors-test.md`) | `bash harness/run-trace-sec.sh` | — |
| **tous** | `bash harness/ci.sh` (`KIT_K8S=0` : sans le gate `k8s`) | PostgreSQL, OpenBao, Keycloak dev, k3d (auto) |

Un seul test : `bash harness/run-pytest.sh -k test_toggle`.
Cloisonnement : `tests/http/test_cloisonnement_contrat.py` lit les opérations dans le contrat. Une route nouvelle à identifiant y déclare son **fabricant** (comment un compte crée l'objet visé), une route ouverte s'ajoute à `PUBLIQUES` : sans cela le gate `unit` est rouge.
Tests de propriétés (Hypothesis) : fichiers `*_proprietes.py`, profil déterministe déclaré une fois dans `tests/conftest.py` (`KIT_HYPOTHESIS_EXEMPLES=1000` pour une campagne ponctuelle). Une règle du domaine nouvelle reçoit sa propriété, pas seulement ses exemples.
Tester l'e2e sur l'ORM : `TODO_PERSISTENCE=orm bash harness/e2e-smoke.sh`.
**Smoke contre une adresse en service** (ni Docker, ni remise à zéro ; il nettoie ce qu'il crée) :

```sh
E2E_BASE_URL=https://… E2E_EMAIL_A=… E2E_PASSWORD_A=… E2E_EMAIL_B=… E2E_PASSWORD_B=… bash harness/e2e-smoke.sh
```

Second facteur : un compte sans facteur l'enrôle au premier passage du smoke ; un compte déjà
enrôlé donne sa clé TOTP (base 32) par `E2E_TOTP_A` / `E2E_TOTP_B` ; `E2E_ETAT_2FA=<dossier>` garde
la clé et le dernier pas accepté d'un passage à l'autre. Les harnais passent par
`harness/connexion.py` (mot de passe, puis code ; état à côté des identifiants, `<fichier>.2fa`).

Contre un hébergeur réel, ajouter `E2E_PROFIL=public` (parcours allégé, une seconde entre deux
requêtes) et ne faire **qu'un passage** : une rafale de refus fait bloquer l'adresse du poste par
le frontal (guide de déploiement, « Prouver le déploiement »).

Port de PostgreSQL : `KIT_PG_PORT` (défaut 15432, sur 127.0.0.1). Le conteneur `todo-postgres`
est partagé avec les autres kits : chaque kit y a son rôle et sa base, à son nom.

## Migrations

`python -m app.migrate up|down|status` (psycopg seul, sans l'ORM) : applique dans l'ordre les
`database/migrations/pending/*.up.sql` manquantes, les trace dans `schema_migrations` (version,
somme de contrôle, date), **refuse si le fichier d'une migration déjà passée a changé** ; `down`
annule la dernière. Les harnais passent par cet outil, jamais par un `psql` à la main.
**On ne modifie pas une migration jouée : on en écrit une nouvelle.**
`python -m app.migrate --cles up|down|status` fait de même pour le coffre de clés
(`database/cles/`, sur `CLES_DATABASE_URL`).

## Dépendances

- `requirements.txt` — exécution ; `requirements-dev.txt` — tests. Versions **épinglées**.
- `requirements.lock`, `requirements-dev.lock` — transitives **verrouillées avec empreintes**,
  générées par `bash docker/verrouiller.sh` (dans l'image de la cible : Debian 12, Python 3.12).
  **Ne jamais les éditer à la main.** Après un changement : `bash docker/verrouiller.sh` puis
  `bash docker/build.sh` (l'image est reconstruite quand le verrou change). Le gate `verify` (D1)
  échoue si un verrou est désynchronisé.

## Déploiement sur hébergement infogéré

Guide : `deploiement/alwaysdata/README.md` (quel montage choisir, étapes, retour arrière, ce qui
reste au porteur, ce qui n'est pas prouvé). En bref :

- `deploiement/alwaysdata/construire.sh` — prépare la livraison **sur le poste** (dépendances
  installées depuis le verrou, dans une image Debian 12 + Python 3.12). Le serveur n'installe rien.
- `deploiement/alwaysdata/deployer.sh <hôte ssh> <compte> <instance> <adresse publique>` —
  rejouable : envoi sous un autre nom, bascule atomique d'un seul lien (`lancer.sh` et `wsgi.py`
  vivent dans la version et basculent avec elle), version précédente gardée, `.env` créé
  sur le serveur au premier passage (secrets tirés là-bas) et jamais réécrit. Avec le jeton
  `ALWAYSDATA_TOKEN` (fichier `.env` du kit, ignoré par git, ou environnement), il crée d'abord
  ce qui manque chez l'hébergeur, après l'avoir annoncé : l'utilisateur de base
  `<compte>_<instance>`, la base du même nom, le site (retrouvé par son adresse ; `KIT_MONTAGE=A|B`
  choisit le type du site créé), sans jamais modifier ni supprimer l'existant ; puis il redémarre
  par l'API le site retrouvé par son adresse (`ALWAYSDATA_SITE` n'est plus nécessaire). Sans
  jeton, il s'arrête avant tout envoi si l'instance n'a jamais été préparée, et ne redémarre
  rien. Variables : `KIT_MONTAGE`, `KIT_SSH`, `KIT_SCP`, `KIT_DB_HOTE`, `KIT_DB_PORT`,
  `KIT_DOSSIER`, `KIT_PYTHON`, `KIT_REDEMARRAGE`, `KIT_ATTENTE_CERTIFICAT`.
- `deploiement/alwaysdata/revenir.sh <hôte ssh> <compte> <instance> <adresse publique>` — retour
  arrière : rebascule le lien `courant` sur la version précédente et redémarre ; rejoué, il
  annule le retour ; il ne joue ni ne défait aucune migration.
- `deploiement/alwaysdata/hebergeur.sh`, `hebergeur.py` — les gestes auprès de l'API de
  l'hébergeur (lire l'état, créer ce qui manque, redémarrer) ; `harness/faux-hebergeur.py` — le
  faux serveur d'API de la répétition. **Ces trois fichiers sont identiques dans `kit-actix`,
  `kit-fastapi` et `kit-php` : toute modification se reporte dans les trois** (le gate
  `deploiement` le vérifie).
- Niveau de preuve : les créations par l'API et `revenir.sh` ne sont prouvés qu'en répétition
  locale, contre le faux serveur d'API ; non prouvé chez l'hébergeur (voir le guide).
- **Montage A** (recommandé) — `deploiement/alwaysdata/lancer.sh` : programme utilisateur, uvicorn.
  **Montage B** — `wsgi.py` : site Python de l'hébergeur, uWSGI et pont `a2wsgi` ; pas de
  `lifespan` ni de WebSocket (limites essayées par `harness/pont/essayer.sh`).
- `harness/repeter-deploiement.sh` — la répétition : **à passer au vert avant tout déploiement réel**.

## Contrat — matérialisé, pas décrit

`openapi/todos.openapi.json` **s'écrit en conception**, avant le code, avec un exemple par schéma
de réponse (la maquette les sert) : il n'est **jamais régénéré depuis le code**
(`../skills/contrat-api.md`, élément 0). FastAPI génère son propre spec depuis les routes et les
schémas Pydantic ; le gate `verify` (C1) compare leurs **formes**, opération servie par opération
servie (paramètres, corps, codes, schémas cités, sécurité ; ni textes ni exemples), et vérifie que le
contrat exige une identité sur les todos. Le contrat peut être en avance sur le code : ses opérations
pas encore servies sont listées dans `harness/rapports/contrat/a-servir.txt`, et ne bloquent qu'avec
`CONTRAT_COMPLET=1` (avant la promotion) ; le fuzz et le DAST n'importent que les opérations servies
(`harness/contrat_servi.py`). Un écart se corrige **dans le code** ; un changement de contrat se décide,
s'écrit à la main dans le fichier et se trace (ADR ou amendement du PRD).
`frontend-todos/scripts/gen-api.mjs` génère du contrat le client **TypeScript typé** `api.ts`
(tous les verbes, tous les paramètres de chemin, les paramètres de requête ; il échoue si une
opération ne peut pas être générée), qui porte les **schémas de sécurité** (`securitySchemes`,
`operationSecurity`) et, pour une opération qui redirige (succès en 3xx), son chemin dans
`navigations` (`location.assign`, jamais un fetch). Le gate `contrat` (`run-contract.sh`) vérifie qu'`api.ts` est à jour.
**Ne jamais éditer `api.ts` à la main.** `harness/dump_openapi.py` écrit seulement un relevé du
spec généré (`harness/rapports/contrat/genere.openapi.json`), pour comparer ou amorcer.

Après un changement de contrat décidé (fichier modifié à la main, puis le code) :

```sh
docker run --rm -v "$PWD":/app -w /app -e PYTHONPATH=/app todo-kit-fastapi:local python harness/verify.py
docker run --rm -v "$PWD":/app -w /app/frontend-todos todo-kit-visual:local bash -lc 'npm ci && npm run build'
VISUAL_MODE=capture bash harness/run-visual.sh   # si le rendu a changé volontairement
```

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
rechargement à chaud, le back relancé par `uvicorn --reload`, sa propre base, les journaux, et une
page de pilotage sur `127.0.0.1:3001` qui montre l'application au format mobile (application
seule : `127.0.0.1:4322`). On y **retouche l'UX** d'un écran qui a émergé du domaine
(`../skills/retouche-ux.md`).

`bash atelier/lancer.sh --maquette` monte la **maquette cliquable** : le même atelier, sans base
ni back. `/api` est l'API simulée depuis `openapi/todos.openapi.json` (Prism) : chaque réponse est
un exemple du contrat, un chemin absent répond 404. On y construit et montre l'îlot avant que le
back existe ; il servira tel quel sur le vrai back. Elle est sans état (une création ne s'ajoute
pas à la liste), et le relais de Vite tient une seule session fictive en deux temps, comme le vrai
back : une connexion réussie (`POST /api/auth/login`) ouvre la session partielle, un code accepté
(`/api/auth/second-factor/verify` ou la confirmation d'enrôlement) la session ; la déconnexion ferme
les deux. Le contrat vient de la conception : la maquette ne le change pas (même périmètre).

- **Périmètre** : l'îlot (`frontend-todos/` : composants, styles, libellés, enchaînement des
  écrans). Si la retouche demande de toucher `openapi/`, `app/domain/`, `app/application/` ou
  `database/migrations/`, **ne le fais pas** : écris une demande de changement de domaine (la
  phrase de l'utilisateur, l'écran, le changement de contrat pressenti, ce que l'îlot a déjà
  essayé) dans `docs/demandes-domaine/` (modèle : `MODELE.md`), et arrête-toi. Elle repart en
  conception. Ce périmètre est tenu, pas seulement dit : `bash harness/perimetre.sh` compare ces
  zones à leur empreinte d'entrée en session (posée par le service `garde`, effacée à chaque
  `lancer.sh`, montée en lecture seule pour toi) ; le voyant passe alors à **arbitrage**, la fin de
  tour est refusée, et le commit de ces fichiers aussi (`FOYER_ATELIER=1`).
- **Le code tient le contrat** : changer un schéma Pydantic ou une route sous `app/http/` fait
  rougir **C1**. Le voyant rouge ne se règle pas en modifiant `openapi/` : le contrat ferait passer
  le voyant à « arbitrage ». C'est une demande de changement de domaine ; remets le schéma en l'état.
- **Voyant** : le service `garde` rejoue `bash harness/structure.sh` (gates `verify` et
  `architecture`) et `bash harness/perimetre.sh` à chaque sauvegarde, et écrit leur verdict dans
  `atelier/etat/architecture.json`. Un rouge se corrige avant toute autre demande, même si l'écran
  marche.
- **Trois verrous, pas une consigne** : le voyant rouge (ou en arbitrage) se voit ; un tour de
  l'agent ne se termine pas en rouge ni hors du périmètre (hook `Stop` de `.claude/settings.json`,
  trois refus au plus, puis l'humain tranche) ; rien ne se committe en rouge, ni hors du périmètre
  depuis l'atelier (hook `pre-commit`, posé par `atelier/lancer.sh` quand le kit est la racine du
  dépôt). L'agent a le Python du kit et ses dépendances : ses hooks jouent `verify` sans Docker.
  OpenCode n'a pas encore son équivalent du hook `Stop`.
- **Pilote** : le dépôt Foyer est monté en lecture seule sur `/foyer` ; les commandes
  `.claude/commands/foyer-*.md` et les sous-agents `.claude/agents/foyer-*.md` y renvoient.
- **Écarts hérités** : `harness/architecture-ecarts.txt` liste ceux qui existaient à la naissance
  de la règle (la composition faite dans `app/http/`, `GetAccount` sans test). On en retire, on
  n'en ajoute jamais sans ADR.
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
- Respecter l'ordre des couches ; jamais d'infra dans domaine/application (gate H1), jamais une
  couche à rebours (gate `architecture`).
- Toute lecture et écriture d'une donnée d'utilisateur passe par un port qui **prend le
  propriétaire** ; le cloisonnement ne repose jamais sur la seule couche HTTP.
- Migrations `*.up.sql` + `*.down.sql` réversibles, SQL portable (pas de `NOW()`/`SERIAL`) ;
  jamais de compte ni de secret dans une migration.
- Aucun secret en dur, en argument de commande ni dans une sortie (gate G1) ; les harnais tirent
  leurs mots de passe à chaque exécution.
- Regénérer contrat + client après toute modif des routes/schémas.
- Toute décision structurante en ADR (`docs/adr/`).
- Un commit par étape ; mettre à jour le registre d'état du projet consommateur.
