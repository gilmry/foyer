# AGENTS.md — kit-php (PHP hexagonal, full-stack, déployable sur hébergement infogéré)

Contrat agent du **kit de référence Foyer**. Archétype **stateful full-stack** ; PHP hexagonal,
adaptateur HTTP de référence **API Platform / Symfony** (un adaptateur vanilla sans framework
reste prouvé), front îlot Svelte, gates exécutés via Docker sur **images publiques**. Le domaine
d'exemple est **Todo**, avec **comptes et cloisonnement par propriétaire** — pour un nouveau
projet, l'agent remplace le périmètre `Todo` par le sien (cf. `pilote/journeys/nouveau-projet.md`,
étape B0) et garde le socle d'authentification.

**Marche direct après clone** : `bash docker/build.sh` (une fois) puis `bash harness/ci.sh`.
Ce kit fait partie de la famille de kits Foyer — voir `../KITS.md`.

## Architecture et sa loi

Ordre des couches (dépendances vers l'intérieur — **le violer casse un invariant**) :

```
Domain (pur) → Application (use-cases, ports) → Adapter (PDO, Doctrine, horloge, hachage) → Http (API Platform | vanilla) → Frontend (îlot Svelte, client généré)
```

- `src/Domain/Todo/` — entité `Todo` (invariants dans le constructeur : libellé non vide,
  **propriétaire obligatoire**), `TodoRules`, ports (`TodoRepository`, `Clock`, `IdGenerator`).
- `src/Domain/Account/` — `Account`, ports `CurrentUser` (l'identité), `AccountRepository`,
  `AccessTokenRepository`, `PasswordHasher` (Argon2id, `needsRehash` : une empreinte d'un autre
  algorithme est refaite à la connexion suivante), `TokenGenerator`. `src/Domain/Identity/` —
  identité déléguée : `ExternalIdentity`, `OidcRules` (revendications du jeton d'identité), port
  `IdentiteDeleguee`. **Aucun `PDO`, SQL, Symfony ni
  API Platform dans `Domain/` et `Application/`** (gate H1).
- `src/Application/Todo/` — `CreateTodo`, `ListTodos` (liste bornée), `GetTodo`, `ToggleTodo`,
  `DeleteTodo`. `src/Application/Account/` — `RegisterAccount`, `IssueAccessToken`,
  `ResolveAccessToken`, `RevokeAccessToken`, `RevoquerAcces` (toutes les sessions et tous les jetons
  d'un compte). `src/Application/Identity/` — `ConnecterIdentiteDeleguee`.
- `src/Adapter/` — persistance enfichable (ci-dessous), comptes et jetons (PDO), hacheur,
  `Migration/Migrator`, et `Services` : la **racine de composition**, la même pour les deux
  adaptateurs HTTP et pour les outils `bin/`.
- `src/Http/` — `Front` (contrôleur frontal), `Problem` (erreurs RFC 9457), `SecurityHeaders` ;
  `src/Http/ApiPlatform/` (noyau Symfony, sécurité, ressource) ; `src/Application.php` (vanilla).

### Cloisonnement par propriétaire (ADR-001)

**Toute** méthode du port `TodoRepository` prend le propriétaire (`find($ownerId, $id)`,
`findAll($ownerId, $limit, $offset)`, `save($ownerId, $todo)`, `delete($ownerId, $id)`, `deleteAllOf($ownerId)` pour l'effacement) : le
cloisonnement est dans les adaptateurs de persistance, pas seulement dans la couche HTTP. Les cas
d'usage lisent l'identité par le port `CurrentUser`, **jamais dans la requête**. Un todo d'autrui
et un identifiant inexistant donnent le même 404. Décisions et ce qui est écarté :
[`docs/adr/ADR-001-authentification.md`](docs/adr/ADR-001-authentification.md).

### HTTP — choix enfichable (clé `http`, variable `TODO_HTTP`)

Un seul contrat (`openapi/todos.openapi.json`), deux adaptateurs alignés dessus : liste = tableau
JSON borné, `DELETE` → 204, erreurs au format problème, champ inconnu → 400, validation → 422.

- `apiplatform` (**référence, défaut**) : API Platform + `symfony/security-bundle`. Ressource DTO
  (`Resource/TodoResource`, entrée `Resource/TodoInput` validée par `symfony/validator`,
  désérialisation stricte), **State Provider/Processor** délégant aux cas d'usage. Authentification
  par **session** en deux temps (`POST /api/login` puis le **second facteur** TOTP,
  `/api/auth/second-factor/…`, session partielle `kit_preauth` ; cookie `HttpOnly`,
  `SameSite=Strict`, `Secure` en https ; ADR-003) **et** par **jeton porteur** (`POST /api/tokens`
  **depuis une session de moins de cinq minutes**, jamais sur le mot de passe ;
  `Authorization: Bearer`). `access_control` ferme tout `/api` sauf connexion, inscription, routes
  du second facteur et sonde ; chaque opération déclare en plus sa sécurité. Limitation des essais
  par un limiteur du kit branché sur `login_throttling` (clé = courriel normalisé, un seul compteur
  pour le mot de passe et le code, essai réservé en base avant la vérification, verrou croissant
  de 60 s à 1 h), inscription sans oracle (202), sessions expirées par l'application, contrôle de
  l'en-tête `Origin` (CSRF).
  Documentation OpenAPI : `GET /api/docs.jsonopenapi`. Gate : `bash harness/e2e-apiplatform.sh`.
- `vanilla` : routeur maison (`src/Application.php`), sans Composer. En identité interne, **jeton
  porteur seulement**, vérifié contre la même table ; ni session, ni connexion par mot de passe, ni
  inscription, ni émission de jeton (ADR-001 dit pourquoi). Les opérations qu'il sert sont listées
  dans `Application::OPERATIONS` (avec le schéma de sécurité de chacune) ; le routeur refuse toute
  autre en 404, et le gate `verify` (C1) vérifie qu'elles sont au contrat sans y être plus
  ouvertes. En identité déléguée, `Application::OPERATIONS_DELEGUEES`, jugée de même : le contrat
  d'apiplatform, session gardée en base (ci-dessous). Gate : `bash harness/e2e-smoke.sh`.

### Persistance — choix enfichable (clé `persistence`, variable `TODO_PERSISTENCE`)

Même port `TodoRepository`, deux implémentations (`src/Adapter/Todo/RepositoryFactory.php`) :
`cqrs` (défaut, SQL pur, `TodoQueries`/`TodoCommands`) et `doctrine` (ORM, `Doctrine/TodoRecord`
mappé au domaine pur). Le gate `integration` rejoue le parcours **et le cloisonnement** sur les
deux. Comptes et jetons sont en PDO seul (ADR-001). Choix = point d'ADR, pas une question au PO.

## Configuration

`src/Config.php` assemble trois couches : défauts sûrs (inscription fermée) ← **fichier**
`src/config.php` (droits 600, jamais versionné ; gabarit : `src/config.example.php`) ← **variables
d'environnement** (`TODO_HTTP`, `TODO_PERSISTENCE`, `DB_*`, `KIT_SECRET`, `KIT_PUBLIC_URL`,
`KIT_REGISTRATION`, `KIT_SECOND_FACTEUR`, `TODO_MFA_KEY`, `TODO_MFA_KEY_ANCIENNES`, `KIT_VAR_DIR`, `KIT_LOG_LEVEL`, `KIT_LOGIN_IP_LIMIT`, `KIT_SESSION_IDLE`,
`KIT_SESSION_MAX`, `TODO_IDENTITE`, `OIDC_*`), prioritaires. Sur un hébergeur, le fichier
fait foi ; le harnais passe par les variables.

- `secret` : secret de l'instance, 32 caractères au moins : secret du noyau Symfony et, dérivée par HKDF, clé
  HMAC des empreintes de jetons porteurs (ADR-001, amendé). **Exigé par les deux adaptateurs HTTP** ; le changer
  révoque tous les jetons. **Aucun défaut, aucun littéral** (gate G1) ; tiré au hasard
  par le harnais (`var/harness/kit.env`) et par `deployer.sh` sur le serveur.
- `public_url` : fixe l'origine admise (CSRF), le drapeau `Secure` et HSTS, sans regarder la requête.
- `registration` : `open` | `closed` (défaut `closed`).
- `second_factor` : `exige` (défaut) | `facultatif` | `suspendu` (ADR-003 §6 ; crochet par compte
  `requisPour` dans `Adapter/Services`).
- `mfa_key` (`TODO_MFA_KEY`) : clé d'instance du second facteur, 64 caractères hexadécimaux (secret
  TOTP chiffré, ADR-003 §3). **Exigée hors `suspendu`** : sans elle, aucun adaptateur ne sert l'API.
  **Aucun défaut, aucun littéral** ; tirée par le harnais et par `deployer.sh` sur le serveur
  (`.mfakey`, droits 600). La perdre ferme tous les seconds facteurs. `mfa_key_anciennes`
  (`TODO_MFA_KEY_ANCIENNES`, virgules) : anciennes clés encore lues après rotation.
- `identite` (`TODO_IDENTITE`) : `interne` (défaut) | `oidc`, identité déléguée à un fournisseur
  OpenID Connect (ci-dessous). `oidc` exige `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`
  (fichier d'environnement, jamais en argument), `OIDC_REDIRECT_URI` (et `OIDC_ISSUER_INTERNE` si
  le fournisseur est joint par un autre nom) ; incomplète : refus de démarrer. Servie par les deux
  adaptateurs.
- `var_dir` : journaux (`log/kit.log`), sessions. Jamais le répertoire temporaire du système.
  Les compteurs d'essais sont en base (table `attempt_windows`).
- `login_ip_limit` (50 par minute, 0 = aucun), `session_idle` (7200 s), `session_max` (43200 s).
- `db_migrations` (`DB_MIGRATIONS_USER`, `DB_MIGRATIONS_PASSWORD`, facultatif) : compte de base des
  **migrations** (seconde barrière, ADR-004). Posé, `bin/migrate.php` et `harness/reset-db.php`
  migrent par lui et n'accordent au login de `db` que les vues et les tables sans propriétaire de
  ligne ; à ne donner qu'aux migrations, jamais au serveur web. Absent : un seul compte.

## Seconde barrière (ADR-004, SEC-K39)

La table des tâches est privée (`todos_lignes`) ; l'application lit et écrit la vue `todos`
(`SQL SECURITY DEFINER … WITH CASCADED CHECK OPTION`), qui ne rend que le propriétaire posé par
la connexion (`mon_contexte`, `CONNECTION_ID()`). Le décorateur `Adapter/Todo/BarriereDeLigne`
pose et retire ce contexte autour de chaque opération des deux dépôts. Toute table à `owner_id`
suit ce modèle (règle **R1** de `verify`). Un outil qui compte ou lit les tâches de tous passe par
`todos_lignes` et le compte des migrations (`kit_php_mig` dans le harnais), jamais par la vue.
Le site déployé chez l'hébergeur est à un compte (son API n'en crée qu'un).

## Identité déléguée (ADR-005, SEC-K50)

`TODO_IDENTITE=oidc` (les deux adaptateurs) : code d'autorisation, client confidentiel, PKCE S256,
`state` et `nonce` ; la demande en cours en base (`oidc_requests`, état en empreinte seulement,
consommée une fois) ; jeton d'identité vérifié par `firebase/php-jwt` (BSD-3-Clause), algorithmes
asymétriques seulement, revendications par `OidcRules`. Le compte est désigné par (émetteur,
sujet), créé à la première connexion, **jamais rattaché par le courriel** ; il n'a ni mot de passe
ni index de courriel. Connexion, inscription et routes du second facteur : 403 (santé
`secondFactor: delegue`) ; en `interne`, les routes déléguées : 404. Le retour ouvre la même
session ; la déconnexion rend `{endSessionUrl}`. Fournisseur injoignable : `/#connexion-indisponible`
au retour, 503 au départ. L'îlot montre l'écran de connexion déléguée et suit les `navigations`
du client généré. Gate : `bash harness/e2e-oidc.sh` (Keycloak dev, `todo-keycloak-php` sur
127.0.0.1:18182), la même liste d'assertions sur apiplatform puis sur vanilla. Sur vanilla
(SEC-K51), le retour ouvre une session gardée en base (`web_sessions`, migration 0010 : empreinte
HMAC de l'aléa du cookie `kit_session`, `session_idle` et `session_max`, révocation SEC-K48, compte
effacé), origine contrôlée sur les requêtes non sûres, jeton porteur émis depuis une session de
moins de cinq minutes ; les dépendances Composer y sont chargées en mode `oidc` seulement (503
sans elles).

## Protection par personne (ADR-002, foyer#59)

Deux standards, choisis par `TODO_PROTECTION` : `clair` (défaut, anciens standards) ou
`par-personne` (nouveaux : une clé de données par personne, conservée enveloppée seulement, dans
un **coffre de clés en base séparée**, `CLES_DB_HOST`, `CLES_DB_PORT`, `CLES_DB_NAME`,
`CLES_DB_USER`, `CLES_DB_PASSWORD`, schéma `database/cles/`). Le port `TodoRepository` est
toujours décoré par `Application/Protection/ProtectedTodoRepository` : le libellé s'écrit
`pp1:<clé>:<base64>` (XChaCha20-Poly1305, lié à sa ligne), les deux adaptateurs HTTP et les deux
persistances sont inchangés.

- `CHIFFREMENT=openbao` : `OPENBAO_ADDR`, `OPENBAO_CLE` (défaut `kit-php`), et `OPENBAO_ROLE_ID` +
  `OPENBAO_SECRET_ID` (AppRole, `.secrets/openbao-app.env`, jamais versionné) ou `OPENBAO_JETON`
  (mode dev du harnais seulement) ; les deux accès sont exclusifs. `CHIFFREMENT=local` :
  développement seulement, refusé dès que `KIT_PUBLIC_URL` est posée.
- Service de clés injoignable, accès coupé, coffre scellé : **503**, jamais une valeur en clair.
  Une tâche dont la clé est détruite n'existe plus (404, absente des listes).
- Pas de cache des clés entre requêtes (PHP n'en garde rien) : une coupure d'accès prend effet à
  la requête suivante. Aux nouveaux standards, le **courriel** est aussi chiffré sous la clé de la
  personne et retrouvé par un **index aveugle** (HMAC du service de clés, clé `<OPENBAO_CLE>-index`,
  SEC-K49) ; un compte dont la clé est détruite est introuvable, et son jeton n'ouvre plus rien,
  sur les deux adaptateurs. Effacement par l'API : `DELETE /api/me`, depuis la session seulement, phrase
  « effacer mon compte » (jamais par jeton ; vanilla ne la sert pas). Écarts avec kit-actix : [`docs/adr/ADR-002-protection-par-personne.md`](docs/adr/ADR-002-protection-par-personne.md).
- Clé maîtresse : outils `harness/secrets/` (`cle-maitresse.sh`, `coffre-serveur.sh`,
  `cles-temporaires.sh`), les mêmes que kit-actix ; clés age **temporaires** pour les gates et le
  développement, jamais vers `secrets/`.
- Servir en local aux nouveaux standards : `ensure_openbao && ensure_cles_db && kit_reset_cles_db`
  puis `kit_serve apiplatform cqrs --env-file var/harness/cles.env -e TODO_PROTECTION=par-personne
  -e CHIFFREMENT=openbao -e OPENBAO_ADDR=http://127.0.0.1:18210 -e OPENBAO_JETON=jeton-racine-du-mode-dev`.

## Contrat API — matérialisé, pas décrit

Source de vérité : `openapi/todos.openapi.json` (opérations, schémas, **schémas de sécurité**).
Le client **TypeScript typé** est **généré** par `frontend-todos/scripts/gen-api.mjs` →
`frontend-todos/src/generated/api.ts` (au `npm run prebuild`), bundlé dans l'îlot ; il porte
`securitySchemes` et `operationSecurity`. **Ne jamais éditer `api.ts` à la main** : le gate
`contrat` le régénère et échoue s'il diverge. Le gate e2e vérifie que la documentation produite
par API Platform couvre chaque chemin du contrat et déclare les deux schémas de sécurité.
Chaque schéma de réponse porte un **exemple** fictif (la maquette les sert) ; ils ne changent pas
le client généré.

## Commandes (gates — noms stables, exit 0 = 🟢)

Aucun PHP local requis : tout passe par Docker, images **publiques** construites par
`bash docker/build.sh` → `todo-kit-php:local` (php:8.3-cli + pdo_mysql + Composer ;
`KIT_PHP_VERSION=8.4` pour changer), `todo-kit-visual:local` (node:22-bookworm + Chromium),
`todo-kit-php-cible:8.3-fcgid` (cible de la répétition : Apache + mod_fcgid + php-cgi ;
`KIT_CIBLE=fpm` pour la variante Apache + PHP-FPM). Les gates les construisent à la volée si absentes.

| Gate | Commande | DB requise |
|---|---|---|
| `verify` (G1/G2/H1/C1/P1/D1/R1/K1 ; R1 : toute table à `owner_id` des migrations est derrière une vue DEFINER, CASCADED CHECK OPTION, liée à `CONNECTION_ID()`, `harness/barriere_de_ligne.php` ; C1 par opération servie : chaque opération de `Application::OPERATIONS` et `OPERATIONS_DELEGUEES` (vanilla) est au contrat sans y être plus ouverte, `harness/contrat_servi.py`, les opérations du contrat que vanilla ne sert pas dans `harness/rapports/contrat/a-servir.txt` ; apiplatform est jugé par la même règle au démarrage de chaque cible jetable, sur la documentation qu'il produit ; P1 : dans un projet dérivé (registre Foyer dont l'origine est écrite), plus aucune variable `TODO_*`, inopérante dans le kit, `harness/residus_kit.py`) | `bash harness/run-verify.sh` | non |
| `plancher` (secrets par Gitleaks, SBOM CycloneDX back et front par Trivy, rattachés au commit ; SCA en rapport de jalon, non bloquant ; rapports dans `harness/rapports/plancher/`) | `bash harness/run-plancher.sh` | non (Docker ; réseau pour la base de Trivy) |
| `lint` (PHPStan niveau 5 (JSON) et, pour les îlots, ESLint avec eslint-plugin-svelte et typescript-eslint (SARIF, `harness/lint-front.sh`, configuration `frontend-todos/eslint.config.mjs`, foyer#85), **rapport d'exigence de jalon, non bloquant** ; `harness/rapports/lint/`) | `bash harness/run-lint.sh` | — |
| `sast` (Opengrep sans réseau, règles locales `harness/sast/*.yml` (SARIF) sur `src/`, `bin/` et `frontend-todos/src` (`front.yml`, le même que kit-fastapi) ; **plancher, échec fermé** (`harness/sast_verdict.py`) : rouge sur tout constat absent de `harness/sast/acceptes.txt`, un tri périmé ou sans raison, une ligne au tri pour une règle `sans_exception`, une règle déclarée non chargée, une erreur ou une notification d'Opengrep (règle illisible), un fichier du produit non analysé, un `.semgrepignore`, ou sans rapport ; `nosemgrep` désactivé ; `harness/rapports/sast/` ; raisons : `harness/sast/TRIAGE.md`) | `bash harness/run-sast.sh` (le gate lui-même : `bash harness/sast-autotest.sh`, témoins `harness/sast/temoins/` ; tests du harnais : `python3 -I harness/tests_harnais.py`) | non |
| `architecture` (sens des dépendances entre couches, un test par cas d'usage, cliquet) | `bash harness/run-architecture.sh` | non |
| `unit` + `bdd` (domaine + application) | `bash harness/run-phpunit.sh` | non |
| `contrat` (client `api.ts` = celui que le contrat génère, octet pour octet ; rouge aussi si le client n'est pas générable, s'il lui manque une opération du contrat ou un schéma de sécurité ; arbre monté en lecture seule) | `bash harness/run-contract.sh` (le gate lui-même : `bash harness/front-autotest.sh`) | non |
| `dast` (OWASP ZAP depuis le contrat, même cible jetable que le fuzz ; **actif par défaut, contre la cible jetable seulement** (`DAST_MODE=passif` pour un diagnostic) ; `DAST_HTTP=apiplatform|vanilla` ; SARIF ; contrat réduit aux opérations servies ; **plancher** : rouge sur une règle absente de `harness/dast/acceptes.txt`, sur une réponse 5xx, sur un journal de la cible où aucune réponse n'est lisible (échec fermé, `harness/dast_verdict.py`), ou sans rapport ; environ 5 min par adaptateur, les deux dans `ci.sh` ; triage : `harness/dast/TRIAGE.md`) | `bash harness/run-dast.sh` | Docker |
| `fuzz` (Schemathesis depuis le contrat réduit aux opérations servies (`harness/contrat_servi.py`, écrit par la cible ; un écart C1 empêche la cible de démarrer), apiplatform **et** vanilla, cible jetable (`harness/cible-jetable.sh` : réseau interne, MySQL en mémoire, login sans privilège, compte de sonde) ; méthodes inattendues sauf QUERY et TRACE, que le serveur intégré de PHP refuse lui-même en 501 (`harness/fuzz/schemathesis.toml`) ; **plancher** : rouge sur toute erreur 500, un adaptateur sans passage, ou sans rapport ; `harness/rapports/fuzz/`) | `bash harness/run-fuzz.sh` | Docker |
| `mutation` (Infection sur `src/Domain` et `src/Application`, PHPUnit du kit, PCOV (`harness/mutation/Dockerfile`), sans réseau ; **plancher** : rouge sous le seuil de `harness/mutation/seuil.txt` ou sans rapport ; environ une minute ; triage des survivants : `harness/mutation/TRIAGE.md`) | `bash harness/run-mutation.sh` | non |
| `integration` (login sans privilège, migrations, cloisonnement CQRS + Doctrine) | `bash harness/run-integration.sh` | **oui** |
| `e2e` vanilla (jeton porteur) | `bash harness/e2e-smoke.sh` | **oui** |
| `e2e` API Platform (session en deux temps, second facteur, jeton depuis la session, scénarios #31) | `bash harness/e2e-apiplatform.sh` | **oui** |
| `visuel` (goldens Chromium) | `bash harness/run-visual.sh` (`VISUAL_MODE=capture` pour régénérer) | **oui** |
| `deploiement` (répétition locale, 4 combinaisons) | `bash harness/repeter-deploiement.sh` | MariaDB jetable |
| `doc-vivante` (preuve de valeur ; bloquant, dans `ci.sh`) | `bash harness/run-demo.sh` → `harness/demo/vitrine/` | **oui** |
| `oidc` (identité déléguée, ADR-005 : Keycloak dev, PKCE, demande à usage unique, compte jamais rattaché par le courriel, routes par mot de passe et du second facteur en 403, fournisseur injoignable, écran de connexion déléguée dans l'îlot par Chromium ; la même liste sur apiplatform puis vanilla (session en base, SEC-K51) ; rien de secret en base ni au journal) | `bash harness/e2e-oidc.sh` | **oui** + Keycloak (auto) |
| `k8s` (architecture Sluis, ADR-006 : k3d jetable, zones production et confiance, OpenBao raft, MySQL par zone, image FrankenPHP non-root sans shell scannée par Trivy sans exception, e2e-apiplatform contre le cluster en HTTPS, seconde barrière sur la base du cluster, réseau fermé, Pod Security, effacement, perte totale reconstruite depuis une clé age ; `KIT_K8S=0 bash harness/ci.sh` le saute et le dit ; `K8S_GARDER=1` laisse le cluster d'un passage rouge pour le diagnostic : le kubeconfig est dans le dossier affiché, à effacer ensuite avec `k3d cluster delete kit-php-gate` ; `deploiement/k8s/README.md`) | `bash harness/e2e-k8s.sh` | k3d (auto) |
| `atelier` (l'atelier de retouche UX démarre, recharge, garde l'architecture et le périmètre ; hors `ci.sh`) | `bash harness/e2e-atelier.sh` | MySQL de l'atelier |
| `maquette` (la maquette cliquable démarre sans base ni back : l'îlot par Vite sur l'API simulée depuis le contrat et ses exemples, 404 hors contrat, 422 déclaré sur un corps invalide, session de maquette, voyant en arbitrage si le contrat change ; sur une copie jetable du kit) | `bash harness/e2e-maquette.sh` | non (image Prism épinglée, projet compose à lui, détruit en fin) |
| `chiffrement` (port `Chiffreur`, variantes `clair`, `local`, `openbao` ; les deux adaptateurs HTTP et les deux persistances aux nouveaux standards ; une clé ouverte une fois par requête ; OpenBao arrêté → 503 sans libellé ; ADR-002) | `bash harness/e2e-chiffrement.sh` | **oui** + OpenBao dev (auto) |
| `restauration-cle` (perte d'OpenBao, clé maîtresse SOPS/age du dépôt, ADR-002) | `bash harness/e2e-restauration-cle.sh` | OpenBao dev (auto) |
| `coffre-serveur` (OpenBao serveur, AppRole, exercice de compromission, descellement, ADR-002) | `bash harness/e2e-coffre-serveur.sh` | **oui** + OpenBao serveur (auto) |
| `effacement` (nouveaux standards de bout en bout : rotation et `account.php rewrap`, droit à l'effacement, sauvegardes restaurées, reconstruction totale depuis une clé age, ADR-002) | `bash harness/e2e-effacement.sh` | **oui** (deux bases) + OpenBao serveur (auto) |
| `trace-sec` (chaque exigence du kit, `SEC-Kxx` dans `docs/modele-de-menaces.md`, et du projet, `SEC-xxx` dans `docs/conception/04-architecture.md`, citée par un test (`tests/`, `harness/integration-todos.php`, les e2e) ; aucune citation inconnue ; `TRACE_SEC_EXIGE` pour la story, `TRACE_SEC_COMPLET=1` avant promotion ; dispenses motivées : `docs/sec-hors-test.md`) | `bash harness/run-trace-sec.sh` | non |
| `mutants` (mutants **déclarés** dans `tests/mutants/catalogue.toml`, chacun tiré d'une exigence SEC-Kxx ou SEC-xxx ou d'une règle suivie, joués sur une copie, jugés par le PHPUnit du kit fichier par fichier, sans base ni réseau ; rouge si la réalité diffère de la déclaration ; `MUTANTS_BASE=<commit>` ne joue que les fichiers changés ; décision `skills/ADR-mutants-declares.md` de Foyer) | `bash harness/run-mutants.sh` (le gate lui-même : `bash harness/mutants-autotest.sh`) | non |
| **tous** | `bash harness/ci.sh` | **oui** |

Un seul test : `bash harness/run-phpunit.sh --filter TodoTest`.
E2E sur Doctrine : `TODO_PERSISTENCE=doctrine bash harness/e2e-apiplatform.sh`.
Le harnais se connecte comme un navigateur, en deux temps : `harness/connexion.py`
(`session`, `jeton`, `code`) et `e2e_session` (`harness/lib-e2e.sh`) enrôlent un compte neuf et
calculent les codes ; la clé TOTP et le dernier pas accepté sont gardés à côté des identifiants
(`<fichier>.2fa`, droits 600 ; `E2E_ETAT_2FA` pour les garder d'un passage à l'autre).
E2E contre une adresse existante (ni Docker ni remise à zéro, nettoie ce qu'il crée) :
`E2E_BASE_URL=https://… E2E_A_EMAIL=… E2E_A_PASSWORD=… E2E_B_EMAIL=… E2E_B_PASSWORD=… bash harness/e2e-apiplatform.sh`
(plus `E2E_C_EMAIL=… E2E_C_PASSWORD=…`, un compte jetable que le profil complet efface par l'API ;
sans lui, ce bloc est écrit « non joué »)
et `E2E_BASE_URL=https://… E2E_A_TOKEN=… E2E_B_TOKEN=… bash harness/e2e-smoke.sh`.
Contre un hébergeur réel, ajouter `E2E_PROFIL=public` (parcours allégé, une seconde entre deux
requêtes) et ne faire **qu'un passage** par combinaison : une rafale de refus fait bloquer l'adresse
du poste par le frontal (guide de déploiement, « Vérifier »).

### Base du harnais : un login sans privilège

Les gates montent `todo-mysql` (mysql:8.0, `127.0.0.1:13306`) et y créent, de façon idempotente,
l'utilisateur **`kit_php_app`** : droits sur la base `todo` seulement (ni `root`, ni `SUPER`, ni
`GRANT OPTION`), mot de passe tiré dans `var/harness/kit.env` (droits 600). **Tous** les gates s'y
connectent ; `integration` échoue si le login a un privilège global. MariaDB (la base de la cible)
est couverte par le gate `deploiement`, qui y rejoue aussi `integration`.

### Outils en ligne de commande (PDO seul, sans Composer)

```bash
php bin/migrate.php up|down|status     # applique les migrations manquantes / annule la dernière / liste
php bin/migrate.php up --coffre        # le coffre de clés (CLES_DB_*, database/cles/), base séparée
php bin/account.php create <courriel>  # mot de passe lu sur l'entrée standard, ou tiré et affiché une fois
php bin/account.php token <courriel>   # émet un jeton porteur, affiché une fois
php bin/account.php reset-second-factor <courriel>  # facteur perdu : sessions et jetons révoqués, la connexion suivante réenrôle
php bin/account.php erase <courriel>   # droit à l'effacement : clés de la personne d'abord, puis tâches et compte
php bin/account.php rewrap             # après une rotation de la clé maîtresse (ADR-002, point 6)
php bin/account.php replay-journal     # après la restauration d'une sauvegarde du coffre de clés
php bin/account.php renew-keys <courriel>|--all  # clés exposées : nouvelle clé, données réécrites, puis anciennes détruites
php bin/account.php protect-existing   # rétrofit : protège les libellés clairs hérités, par lots
php bin/warmup.php                     # préchauffe le cache du noyau (poste seulement ; exige vendor/)
```

`migrate.php` trace les migrations dans `schema_migrations` (version, somme de contrôle, date) et
**refuse** d'avancer si une migration déjà passée a changé. Les harnais n'exécutent jamais un
fichier SQL à la main : ils passent par cet outil (`harness/reset-db.php`).

### Front (îlot)

```bash
cd frontend-todos && npm install && npm run build   # → public/todos-island/index.js
```

L'îlot **n'écrit jamais d'URL d'endpoint en dur** : il passe par le client généré. Quand l'API
répond 401 il montre le formulaire de connexion (et d'inscription si elle est ouverte), puis selon
l'étape rendue l'écran du code ou celui de l'enrôlement et des codes de récupération ; avec
l'adaptateur vanilla, un champ de jeton. Le jeton n'est gardé qu'en mémoire.

### Servir l'app en local

```bash
source harness/ensure-images.sh && ensure_php_image && ensure_vendor && ensure_mysql && kit_reset_db
kit_serve apiplatform cqrs      # → http://127.0.0.1:8080 (inscription ouverte) ; kit_stop pour arrêter
```

## Déploiement sur hébergement infogéré

Point d'entrée de production : `public/index.php` + `public/.htaccess` (réécriture vers le
contrôleur frontal, en-tête `Authorization` transmis à PHP, fichiers cachés refusés). Les en-têtes
de sécurité sont posés par l'application. Une erreur de base → 503 générique.

```bash
bash deploiement/alwaysdata/deployer.sh <hôte ssh> <compte> <instance> <adresse publique>
bash deploiement/alwaysdata/revenir.sh  <hôte ssh> <compte> <instance> <adresse publique>   # retour arrière
```

`vendor/` et le cache du noyau sont construits **sur le poste** ; versions datées, bascule
atomique du lien `courant`, version précédente gardée, configuration créée une fois sur le serveur.

Avec le jeton d'API `ALWAYSDATA_TOKEN` (dans l'environnement, ou dans le `.env` du kit, ignoré
par git), `deployer.sh` crée d'abord ce qui manque chez l'hébergeur, après
l'avoir annoncé : l'utilisateur de base `<compte>_<instance>`, la base du même nom, le site PHP
(retrouvé par son adresse, racine `<instance>/courant/public`). Il ne modifie ni ne supprime rien
d'existant ; si `KIT_DB_NAME` ou `KIT_DB_USER` sortent de la convention, il ne crée rien. Sans
jeton, il s'arrête avant tout envoi si l'instance n'a jamais été préparée. `revenir.sh` rebascule
le lien `courant` sur la version précédente (un site PHP ne se redémarre pas) ; rejoué, il annule
le retour ; il ne joue ni ne défait aucune migration. Ces créations et `revenir.sh` ne sont
prouvés qu'en répétition locale, contre le faux serveur d'API : non prouvé chez l'hébergeur.

Fichiers communs aux trois kits : `deploiement/alwaysdata/hebergeur.sh`, `hebergeur.py` (les
gestes auprès de l'API de l'hébergeur : lire l'état, créer ce qui manque, redémarrer) et
`harness/faux-hebergeur.py` (le faux serveur d'API de la répétition). **Ces trois fichiers sont
identiques dans `kit-actix`, `kit-fastapi` et `kit-php` : toute modification se reporte dans les
trois** (le gate `deploiement` le vérifie).
Guide, retour arrière et tableau de ce qui est prouvé : [`deploiement/alwaysdata/README.md`](deploiement/alwaysdata/README.md).
Séquence du rôle : `pilote/roles/deployeur-heberge.md`.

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
rechargement à chaud, le back par le serveur intégré de PHP (même contrôleur frontal que sur
l'hébergeur, API Platform), sa propre base MySQL, les journaux, et une page de pilotage sur
`127.0.0.1:3002` qui montre l'application au format mobile (application seule : `127.0.0.1:4323`).
On y **retouche l'UX** d'un écran qui a émergé du domaine (`../skills/retouche-ux.md`).

`bash atelier/lancer.sh --maquette` monte la **maquette cliquable** : le même atelier, sans base
ni back. `/api` est l'API simulée depuis `openapi/todos.openapi.json` (Prism) : chaque réponse est
un exemple du contrat, un chemin absent répond 404. On y construit et montre l'îlot avant que le
back existe ; il servira tel quel sur le vrai back. Elle est sans état (une création ne s'ajoute
pas à la liste), et le relais de Vite tient une seule session fictive, ouverte par une connexion
réussie (`POST /api/login`), fermée par la déconnexion. Le contrat vient de la conception : la
maquette ne le change pas (même périmètre).

- **Périmètre** : l'îlot (`frontend-todos/` : composants, styles, libellés, enchaînement des
  écrans). Si la retouche demande de toucher `openapi/`, `src/Domain/`, `src/Application/` ou
  `database/migrations/`, **ne le fais pas** : écris une demande de changement de domaine (la
  phrase de l'utilisateur, l'écran, le changement de contrat pressenti, ce que l'îlot a déjà
  essayé) dans `docs/demandes-domaine/` (modèle : `MODELE.md`), et arrête-toi. Elle repart en
  conception. Ce périmètre est tenu, pas seulement dit : `bash harness/perimetre.sh` compare ces
  zones à leur empreinte d'entrée en session (posée par le service `garde`, effacée à chaque
  `lancer.sh`, montée en lecture seule pour toi) ; le voyant passe alors à **arbitrage**, la fin de
  tour est refusée, et le commit de ces fichiers aussi (`FOYER_ATELIER=1`).
- **Rechargement du back** : PHP relit le code à chaque requête ; le conteneur compilé de Symfony
  (noyau en « prod », sans débogage) est vidé par le back à chaque sauvegarde dans `src/` (« [back]
  rechargé » dans les journaux). Les dépendances Composer et `var/` de l'atelier vivent dans des
  volumes : le code est monté en lecture seule pour le back.
- **Voyant** : le service `garde` rejoue `bash harness/structure.sh` (gates `verify` et
  `architecture`, PHP seul, sans Composer) et `bash harness/perimetre.sh` à chaque sauvegarde, et
  écrit leur verdict dans `atelier/etat/architecture.json`. Un rouge se corrige avant toute autre
  demande, même si l'écran marche.
- **Trois verrous, pas une consigne** : le voyant rouge (ou en arbitrage) se voit ; un tour de
  l'agent ne se termine pas en rouge ni hors du périmètre (hook `Stop` de `.claude/settings.json`,
  trois refus au plus, puis l'humain tranche) ; rien ne se committe en rouge, ni hors du périmètre
  depuis l'atelier (hook `pre-commit`, posé par `atelier/lancer.sh` quand le kit est la racine du
  dépôt). L'agent a PHP : ses hooks jouent les gates sans Docker. OpenCode n'a pas encore son
  équivalent du hook `Stop`.
- **Pilote** : le dépôt Foyer est monté en lecture seule sur `/foyer` ; les commandes
  `.claude/commands/foyer-*.md` et les sous-agents `.claude/agents/foyer-*.md` y renvoient.
- **Écarts hérités** : `harness/architecture-ecarts.txt` liste ceux qui existaient à la naissance
  de la règle (la couche HTTP reçoit la racine de composition `TodoApp\Adapter\Services`). On en
  retire, on n'en ajoute jamais sans ADR.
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

- **Respecter l'ordre des couches** ; ne pas mettre de logique métier dans un adaptateur HTTP ni
  d'infra dans le domaine (gates H1 et `architecture`).
- **Le propriétaire ne vient jamais de la requête.** Tout nouveau port de repository prend le
  propriétaire dans chaque méthode ; toute nouvelle ressource API Platform déclare sa sécurité,
  a un DTO d'entrée validé et une désérialisation stricte.
- **Ne jamais committer `src/config.php` ni `var/`** — cf. `.gitignore`, gate G1. Aucun secret en
  argument de commande ni dans une sortie. Aucun compte à mot de passe connu posé par migration.
- **`composer.lock` est versionné** : `composer update` se fait dans l'image du kit, puis les gates.
- **Toute migration** `NNNN_*.up.sql` a son `*.down.sql` réversible, SQL portable MySQL/MariaDB (pas
  de `NOW()`/`AUTO_INCREMENT`) — gate G2. **Ne jamais modifier une migration déjà passée** : en
  écrire une nouvelle.
- **Régénérer le client** après toute modif du contrat OpenAPI ; ne pas l'éditer à la main.
- Un **commit par étape conclusive** ; mettre à jour le registre d'état du projet consommateur
  (`PROJET.md`/`RETROFIT.md`/`RELEASE.md` à sa racine, cf. `pilote/state.template.md`).

## Gate `visuel` — outillé

- Harnais dans `harness/visual/` : Chromium Playwright, parcours rejoué **sur l'adaptateur de
  référence** : formulaire de connexion (golden `todo-login`), un compte neuf enrôle son second
  facteur par l'UI (goldens `todo-enrolement`, `todo-codes-recuperation`, clé et codes masqués),
  puis le compte de démonstration se connecte en deux temps (golden `todo-code`), liste (goldens
  `todo-page`, `todo-island`), déconnexion. Comparaison par `pixelmatch` (tolérance 0,5 %).
- Puis le même îlot **sur l'adaptateur vanilla** : champ de jeton, jeton collé, liste, bascule,
  oubli du jeton. Parcours fonctionnel, sans golden : il prouve que le front marche sur les deux.
- Rendu stabilisé (focus retiré, animations désactivées, tâches seedées à des secondes distinctes).
- `VISUAL_MODE=capture bash harness/run-visual.sh` régénère les goldens après un **changement de
  rendu intentionnel** (à faire consciemment : c'est le point de bascule D2).
