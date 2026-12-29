# Journal des évolutions — kit-actix

Ce journal dit ce qu'un projet dérivé de ce kit doit faire de chaque changement. La décision est
dans [`../pilote/ADR-evolution-des-kits.md`](../pilote/ADR-evolution-des-kits.md).

- **Catégories** : 🔒 **correctif de sécurité** (à reporter, par `skills/correctif-securite.md`) ·
  ➕ **amélioration facultative** · ⚠️ **changement cassant** (avec sa conduite).
- **Zone** : *socle* (fichier de [`socle.txt`](socle.txt), remplacé en bloc) ou *code du projet*
  (proposition, que le projet adopte, adapte ou refuse).
- Une PR qui change le kit ajoute ici son entrée si le changement compte pour un projet dérivé.
- Le journal est tenu à partir du 2026-11-14. Les entrées sont classées de la plus récente à la plus
  ancienne.

## 2026-12-29

- 🔒 **Cookies : crate `cookie` 0.18.3, sans la fonctionnalité `cookies` d'actix-web**
  (GHSA-8wcq-xq25-7fhm, moyenne). Non atteignable : la faille touche les cookies chiffrés d'un
  serveur qui se duplique par `fork` ; le kit ne chiffre aucun cookie et ne se duplique pas.
  actix-web 4.15 retient `cookie` 0.16 par cette fonctionnalité, coupée ici. Les deux adaptateurs
  lisent les cookies par la même fonction (`valeur_cookie`). Aucun crate nouveau.
  - **Zone** : code du projet (`Cargo.toml`, `Cargo.lock`, `src/http/`).
  - **Conduite** : reprendre la ligne `actix-web` et ses fonctionnalités ; remplacer
    `actix_web::cookie` par `cookie`, `req.cookie(nom)` par `cookie(&req, nom)`, et
    `HttpResponseBuilder::cookie` par un en-tête `Set-Cookie`.

- 🔒 **Navigateur du harnais visuel : Playwright 1.55.1** (GHSA-7mvr-c777-76hp, haute). Non
  atteignable : la faille est dans des scripts d'installation pour macOS, que l'image du kit ne lance
  pas. Outil de test, jamais livré.
  Le Chromium fourni passe de 131 à 140, qui ne réduit plus un `h1` placé dans une `section` : les
  titres de l'îlot grossissaient. Leur taille est maintenant écrite dans l'îlot ; les images de
  référence ne changent pas.
  - **Zone** : code du projet (`harness/visual/package.json`, `package-lock.json`, style de
    `frontend-todos/src/Todos.svelte`, `public/todos-island/`).
  - **Conduite** : reprendre les deux fichiers et la règle `h1`, reconstruire l'îlot, supprimer
    `harness/visual/node_modules` et l'image `todo-kit-visual:local`, puis `bash docker/build.sh` et
    `bash harness/run-visual.sh`. Un écran qui change encore se corrige dans son style : l'image de
    référence ne se refait que sur une décision d'apparence.

- 🔒 **k8s : image d'exécution sur distroless Debian 13, plus aucune exception Trivy** (foyer#81).
  La base `cc-debian12` n'a pas repris deux correctifs de Debian : CVE-2026-84782 (libssl3) et
  CVE-2026-136270 (libc6), toutes deux hautes et non atteignables dans le kit. La base `cc-debian13`
  les porte. Les deux exceptions de `trivyignore.yaml` sont retirées.
  - **Zone** : code du projet (`deploiement/k8s/versions.env`, `deploiement/k8s/trivyignore.yaml`,
    commentaire de `deploiement/k8s/image/Dockerfile`).
  - **Conduite** : reprendre `RUNTIME_IMAGE`, vider `trivyignore.yaml` de ces deux entrées, jouer
    `bash harness/e2e-k8s.sh`. Les binaires restent compilés sur Debian 12 : rien ne change pour
    l'hébergement infogéré. Un projet qui a ajouté une bibliothèque système à son image vérifie
    qu'elle existe sous Debian 13.

## 2026-12-20

Nivellement des trois kits sur la sécurité outillée (décision du PO du 2026-12-20) : kit-actix
reçoit les gates que kit-fastapi a au plancher depuis le 2026-12-02, avec des outils pour Rust.

- ⚠️ **SAST au plancher : `harness/run-sast.sh`**. Opengrep v2.1.0 (binaire, empreinte vérifiée),
  sans réseau, dans l'image du kit, sur `src/` ; neuf règles locales pour Rust
  (`harness/sast/regles.yml` : SQL par `format!`, commande système, `unsafe`, hachage faible, aléa
  prévisible, TLS non vérifié, signature de jeton non vérifiée, secret comparé par `==`, panique dans
  la couche HTTP) ; SARIF. Verdict séparé, `harness/sast/verdict.py` (bibliothèque standard), qui
  échoue fermé : rouge sur un constat absent de `harness/sast/acceptes.txt`, sur un rapport absent,
  illisible ou vide, sur une ligne de tri mal formée. Dans `ci.sh`, environ 2 s.
  - **Mesuré** : 7 constats au premier passage, acceptés avec leur raison (`harness/sast/TRIAGE.md`).
    Témoin : une injection SQL posée exprès dans l'adaptateur CQRS rougit le gate (code 1).
  - **Zone** : code du projet (`harness/run-sast.sh`, `harness/sast/`, une ligne de `ci.sh`,
    `/harness/.outils/` dans `.gitignore`).
  - **Conduite** : reprendre le script, les règles et le verdict ; jouer le gate ; pour chaque
    constat, corriger ou accepter avec sa raison (ligne dans `acceptes.txt`, raison dans
    `TRIAGE.md`) ; ajouter les règles du projet à côté. Un projet dont la revue humaine est réelle
    peut garder ce contrôle au jalon : c'est une décision tracée en ADR.

- ⚠️ **Fuzz du contrat au plancher : `harness/run-fuzz.sh`**. Schemathesis (image épinglée par
  empreinte) engendre des requêtes depuis `openapi/todos.openapi.json` contre une **cible jetable**
  (`harness/cible-jetable.sh` : réseau interne, PostgreSQL à elle, rôle sans privilège, serveur du
  kit compilé dans son volume) ; les deux persistances, sqlx CQRS **et** sea-orm. Verdict séparé,
  `harness/fuzz/verdict.py`, qui échoue fermé : rouge sur un cas en échec, une persistance sans
  passage, un rapport absent, ou une ligne `réponse 5xx` ou `panicked at` au journal du serveur.
  Pour cela, `src/http/mod.rs` reçoit le middleware `journal_5xx` (une ligne sur la sortie
  d'erreur par réponse 5xx : code, méthode, gabarit de route, jamais le contenu).
  - **Mesuré** : 1 317 cas par persistance, aucune 5xx, environ 4 min avec la compilation.
    Témoin : un corps JSON invalide qui fait paniquer le serveur (`expect` au lieu du 400) rougit
    le gate (code 1, 44 paniques par persistance). Deux témoins n'ont **pas** rougi le fuzz : une
    injection SQL dans l'`INSERT` (aucun libellé engendré ne contenait d'apostrophe) et le contrôle
    de l'octet NUL retiré des identifiants ; ils sont vus par le SAST, le DAST et les mutants
    déclarés. Le fuzz cherche la panne, pas la faille.
  - **Zone** : code du projet (`harness/run-fuzz.sh`, `harness/fuzz/`, `harness/cible-jetable.sh`,
    `journal_5xx` dans `src/http/mod.rs` et `src/main.rs`, une ligne de `ci.sh`).
  - **Conduite** : reprendre le middleware, la cible jetable, le script et le verdict ; adapter
    l'amorçage du jeton de la cible si le projet a changé l'authentification ; une 5xx trouvée se
    corrige (jamais de cas exclu sans raison écrite).

- ⚠️ **Modèle de menaces du kit et `trace-sec` sur ses exigences**. `docs/modele-de-menaces.md`
  pose les exigences du kit, `SEC-K01` à `SEC-K22` (identité, cloisonnement, protection par
  personne, enveloppe HTTP), avec la menace et le lieu de chacune ; `docs/sec-hors-test.md` motive les deux
  qu'aucun test ne peut porter (SEC-K20, SEC-K21 : tenues par le SAST, le fuzz et le DAST). Les
  tests existants citent leur exigence (`// @security SEC-Kxx`). `harness/run-trace-sec.sh` prend
  la forme de kit-fastapi : il lit le modèle du kit **et** la conception du projet, et cherche les
  citations dans `tests`, `src` et `harness/e2e-smoke.sh`.
  - **Mesuré** : 20 exigences sur 22 citées, 2 hors test motivées ; vert, y compris avec
    `TRACE_SEC_COMPLET=1`. Témoins : une citation inconnue (`SEC-K99`) et une exigence décitée
    rougissent le gate (code 1).
  - **Zone** : code du projet (`docs/`, commentaires de tests, `harness/run-trace-sec.sh`).
  - **Conduite** : reprendre le modèle et le compléter des menaces du projet ; ce qui était vert
    sans conception est désormais joué sur les exigences du kit : une exigence que le projet a
    retirée du code sort du modèle par décision écrite, pas par effacement de la citation.

- ⚠️ **Gate `mutants` (mutants déclarés), socle : `harness/mutants.py`,
  `harness/mutants-autotest.sh`**. Port pour Rust du gate de kit-fastapi
  (`skills/ADR-mutants-declares.md`) : chaque mutant de `tests/mutants/catalogue.toml` est tiré
  d'une exigence `SEC-Kxx`, rattaché à sa CWE, joué sur une copie par `cargo test` dans l'image du
  kit (compilation d'abord : un mutant qui ne compile pas est signalé à part) ; rouge si la réalité
  diffère de la déclaration. `MUTANTS_BASE=<commit>` ne joue que les fichiers changés. Le gate
  lui-même est testé par `mutants-autotest.sh` (huit cas, environ 30 s).
  - **Mesuré** : 5 mutants (SEC-K05, K06, K07, K10, K11). Au premier passage, le mutant qui retire
    le refus des caractères de contrôle dans un identifiant (SEC-K11, CWE-158) **survivait** : le
    double de dépôt des tests répondait « introuvable » à l'identifiant à octet NUL, comme le
    cas d'usage. Le double se comporte désormais comme PostgreSQL (panne sur un identifiant
    impossible) et le test tue le mutant. Environ 5 min.
  - **Zone** : **socle** pour `harness/mutants.py` et `harness/mutants-autotest.sh` (ajoutés à
    `socle.txt`, `socle.sha256` régénéré) ; code du projet pour `run-mutants.sh`, le catalogue et
    `tests/application.rs`.
  - **Conduite** : remplacer les deux fichiers du socle ; reprendre `run-mutants.sh` et le
    catalogue ; jouer le gate : un survivant est un trou de test, il se tue par un test (seul un
    survivant devient une story, jamais une ligne retirée du catalogue).

- ⚠️ **Mutation au plancher : `harness/run-mutation.sh`**. cargo-mutants 27.1.0, compilé dans
  l'image `todo-kit-mutants:local` (`docker/mutants.Dockerfile` ; le binaire publié exige une
  glibc plus récente que celle de l'image du kit), sans réseau, dans un volume de compilation à lui,
  conteneur nommé et arrêté en sortie. Périmètre **borné** par défaut à `src/application/mod.rs`
  (cas d'usage et cloisonnement), compilation incrémentale sans symboles, délai par mutant de
  120 s. Verdict séparé, `harness/mutation/verdict.py`, qui échoue fermé : rouge sous
  `harness/mutation/seuil.txt`, sur une passe de référence rouge, sans mutant jugé, sans rapport.
  - **Mesuré** : 16 mutants, 8 non compilables ; premier passage 87,5 % (un survivant : le filtre
    des caractères de contrôle dans l'identifiant cité par l'erreur, tué par un test ajouté), puis
    100 % ; seuil 100 % ; 125 s en compilation incrémentale, 11 min à froid. Témoin : le même
    périmètre jugé sans `tests/application.rs` rougit le gate (score 0 %, code 1). Le périmètre
    complet (domaine et application, 334 mutants) dépasse 90 min sur la machine de mesure : il se
    joue au jalon (`MUTATION_FICHIERS='src/domain/** src/application/**'`).
  - **Zone** : code du projet (`harness/run-mutation.sh`, `harness/mutation/`,
    `docker/mutants.Dockerfile`, `ensure_mutants_image` dans `harness/ensure-images.sh`).
  - **Conduite** : reprendre l'image, le script et le verdict ; mesurer le score sur le périmètre du
    projet, poser le seuil à la mesure (cliquet : on ne le baisse que par une décision tracée) ;
    chaque survivant est tué par un test ou accepté avec sa raison dans `TRIAGE.md`.

- ⚠️ **DAST actif au plancher : `harness/run-dast.sh`**. OWASP ZAP 2.17.1 (image épinglée par
  empreinte), depuis le contrat, **actif par défaut et seulement contre la cible jetable**
  (`DAST_MODE=passif` pour un diagnostic) ; SARIF. Verdict séparé, `harness/dast/verdict.py`, qui
  échoue fermé : rouge sur une règle absente de `harness/dast/acceptes.txt`, sur une réponse 5xx ou
  une panique au journal de la cible, sur un rapport absent ou illisible.
  - **Mesuré** : 5 règles au premier passage (cookie anti-falsification lisible par construction,
    quatre signalements d'information ou de confiance faible), acceptées avec leur raison
    (`harness/dast/TRIAGE.md`) ; environ 6 min. Témoin : l'injection SQL posée exprès dans
    l'adaptateur CQRS rougit le gate (règle 40018, 21 réponses 5xx, code 1).
  - **Zone** : code du projet (`harness/run-dast.sh`, `harness/dast/`, une ligne de `ci.sh`).
  - **Conduite** : reprendre le script, le verdict et le tri ; jouer le gate ; corriger ou accepter
    chaque règle avec sa raison. Une règle acceptée l'est pour toute la cible : le contrôle fin
    (cookie de session `HttpOnly`) reste au gate `e2e`.

- ➕ **ESLint des îlots, au jalon (foyer#85)**. `harness/run-lint.sh` joue aussi ESLint 10 sur
  `frontend-todos/` (eslint-plugin-svelte, typescript-eslint sans typage, règles recommandées ; le
  client généré n'est pas relu), par `harness/lint-front.sh` : image node épinglée, sources copiées
  dans le conteneur, `npm ci` du verrou, JSON d'ESLint converti en SARIF sans dépendance
  (`frontend-todos/scripts/eslint-sarif.mjs` ; le formateur SARIF publié tire une seconde copie
  d'ESLint 8). Rapport `harness/rapports/lint/eslint.sarif`, jamais bloquant ; environ 20 s
  (réseau requis pour `npm ci`).
  - **Mesuré** : 0 constat sur l'îlot du kit ; témoin (variable inutilisée, `any`, `debugger`) :
    3 constats au rapport, sortie 0. Le gate `plancher` reste vert (SBOM du front : 195
    composants, aucune vulnérabilité).
  - **Zone** : code du projet (`frontend-todos/package.json` et son verrou : six dépendances de
    développement, `frontend-todos/eslint.config.mjs`, `frontend-todos/scripts/eslint-sarif.mjs`,
    `harness/lint-front.sh`, une ligne de `harness/run-lint.sh`). Ces trois fichiers sont les mêmes
    dans les trois kits.
  - **Conduite** : reprendre les fichiers et les dépendances (`npm install`) ; trier les constats
    en gate review ; les règles propres au projet s'ajoutent dans sa configuration.

- ➕ **Second adaptateur HTTP : Axum (`TODO_HTTP=actix|axum`)**. Comme FastAPI ↔ Starlette et API
  Platform ↔ vanilla dans les deux autres kits, le serveur choisit au démarrage entre Actix (défaut)
  et Axum 0.8 (MIT), sans toucher au domaine ni à l'application. Chaque route a désormais un cœur
  neutre (`*_n`) qui rend une `Reponse` (`src/http/reponse.rs`) ; la résolution de l'identité
  (jeton porteur, session, double soumission) est commune (`auth::resoudre`) ; chaque adaptateur ne
  fait que lire la requête et traduire la réponse (`src/http/axum.rs` pour Axum). Le journal de
  démarrage nomme l'adaptateur (`http actix` ou `http axum`). Axum exige des futurs `Send` : les cas d'usage
  reçoivent l'horloge et le générateur d'identifiants par `&(dyn Clock + Sync)` et
  `&(dyn IdGenerator + Sync)` (domaine et application : borne de type seule, aucun comportement
  changé ; une horloge ou un générateur propre au projet doit être `Sync`).
  - **Mesuré** : `tests/contrat.rs` vérifie que chacun des deux sert exactement les routes du
    contrat ; `e2e`, `conformite` et `fuzz` (deux persistances) verts sur Axum comme sur Actix ;
    `architecture` sans nouvel écart, `sast` sans nouveau constat.
    Témoin : les en-têtes de sécurité retirés de l'enveloppe Axum seule rougissent `e2e` sur Axum
    (17 contrôles en échec, code 1).
  - **Zone** : code du projet (`src/http/`, `src/main.rs`, `Cargo.toml` et son verrou : `axum`,
    `tower-http` avec `fs`, `cookie`, `tokio` avec `net` ; `tests/contrat.rs` ; `TODO_HTTP` passé
    par `e2e-smoke.sh`, `run-conformite.sh`, `cible-jetable.sh`, `serve.sh` ; quatre lignes de
    `ci.sh`). Les rapports sur Axum vont dans `harness/rapports/*-axum/`.
  - **Conduite** : facultatif. Un projet qui a ajouté des routes les écrit en cœur neutre pour les
    reprendre, puis ajoute la route Axum ; sans cela, `tests/contrat.rs` rougit
    (`axum_sert_les_routes_du_contrat_et_elles_seules`). Un projet qui ne veut qu'Actix peut
    retirer `src/http/axum.rs`, ce test et les quatre lignes de `ci.sh`.

- ➕ **Doc vivante bloquante**. `harness/run-demo.sh` entre dans `ci.sh`, comme dans les deux autres
  kits, et rougit si le serveur, le parcours filmé ou la vitrine échoue (il sortait toujours en 0).
  - **Zone** : code du projet (`harness/run-demo.sh`, une ligne de `ci.sh`).
  - **Conduite** : reprendre les deux changements ; la vitrine (`harness/demo/vitrine/`) est
    régénérée à chaque CI.

- ➕ **Harnais : OpenBao dev relancé sans conflit de nom**. `ensure_openbao` (`harness/ensure-images.sh`)
  attend que le conteneur `todo-openbao` arrêté soit supprimé avant d'en relancer un : la
  suppression d'un conteneur `--rm` est asynchrone, et `restauration-cle` échouait par intermittence
  juste après `chiffrement` (« container name already in use »). Les verdicts de `conformite`,
  `fuzz` et `dast` nomment le dossier réel du rapport (`*-axum/` compris).
  - **Zone** : code du projet (`harness/ensure-images.sh`, `harness/e2e-restauration-cle.sh`,
    `harness/run-conformite.sh`, `harness/fuzz/verdict.py`, `harness/dast/verdict.py`).
  - **Conduite** : reprendre si le projet a gardé ces harnais.

- ➕ **k8s : exception datée pour CVE-2026-136270 (glibc de la base distroless)**. Le scan d'image du
  gate `k8s` rougit sur libc6 2.36-9+deb12u14 (Haute, correctif Debian deb12u15) ; distroless
  cc-debian12 n'a pas encore publié de base corrigée (même empreinte le 2026-12-20). Le défaut ne
  touche que les programmes setuid ou setgid, dont l'image n'a aucun : exception dans
  `deploiement/k8s/trivyignore.yaml`, expirant le 2027-01-19 (délai du plan pour une Haute).
  - **Zone** : code du projet (`deploiement/k8s/trivyignore.yaml`).
  - **Conduite** : monter l'épingle `RUNTIME_IMAGE` de `deploiement/k8s/versions.env` dès que la
    base corrigée paraît, puis retirer l'entrée ; au-delà du 2027-01-19, arbitrage du PO.
  - **Décision** : validée par le PO le 2026-12-20 ; à l'échéance, reconstruire si distroless
    publie deb12u15, sinon arbitrage.

- ➕ **Noms de commandes alignés sur les deux autres kits : `harness/run-verify.sh` et
  `harness/run-architecture.sh`**. Fins lanceurs de `harness/verify.sh` et `harness/architecture.sh`
  (règles inchangées) ; `ci.sh` et `AGENTS.md` les appellent. Le journal du pilote nomme désormais
  ces gates `run-verify` et `run-architecture`.
  - **Zone** : code du projet (`harness/run-verify.sh`, `harness/run-architecture.sh`, `harness/ci.sh`).
  - **Conduite** : copier les deux lanceurs ; les anciennes commandes restent valables.

- ⚠️ **Seconde barrière du cloisonnement : politique de ligne PostgreSQL forcée** (ADR-008, SEC-K23,
  transposition de l'ADR-004 de kit-fastapi). Migration `0005_row_level_security` : `todos` sous
  `ENABLE` et `FORCE ROW LEVEL SECURITY`, politique unique `owner_id = todo_proprietaire()` en lecture
  et en écriture, `TRUNCATE` refusé par déclencheur. Les deux adaptateurs (sqlx et sea-orm) passent
  chaque opération par une unité de travail qui pose `set_config('todo.owner_id', …, true)` ; `save`
  devient `UPDATE` puis `INSERT … ON CONFLICT DO NOTHING` ; `owners()` part des comptes ; `accounts
  adopt` lève `FORCE` dans sa seule transaction. Preuves : comparateur du catalogue et requêtes sans
  filtre dans `integration` ; règle **R1** de `verify` (`harness/politique_de_ligne.py`, repris à
  l'identique, python3 requis) ; quatre mutants déclarés, joués par le gate `mutants`, qui accepte
  désormais des sélections `.py` (unittest).
  - **Zone** : socle (`harness/mutants.py`, `harness/mutants-autotest.sh`) et code du projet (migration,
    adaptateurs, `src/bin/integration.rs`, `harness/verify.sh`, `harness/e2e-effacement.sh`,
    `harness/e2e-k8s.sh`, `harness/repeter-deploiement.sh`, `atelier/compose.yml`).
  - **Conduite** : appliquer la migration (`migrate up`) ; toute requête sur une table à propriétaire
    passe par l'unité de travail ; toute nouvelle table à `owner_id` reçoit la même barrière dans sa
    migration (R1 rougit sinon). **Les sauvegardes de la base métier se font par un rôle au-dessus de
    la politique** (superutilisateur ou `BYPASSRLS`) : sous le login applicatif, `pg_dump` ne lit plus
    aucun todo. Une console sous ce login ne voit plus rien sans poser la variable.

- ⚠️ **Second facteur : TOTP, codes de récupération, verrou commun, exigé par défaut** (ADR-009,
  SEC-K24 à SEC-K26, foyer#47 ; repris de kit-fastapi, même contrat). La connexion se fait en deux
  temps : `POST /api/auth/login` rend `LoginView` (`step` : `complete`, `mfa`, `enrolement`) et
  pose, s'il le faut, une session **partielle** (`__Host-todo_preauth`, dix minutes) qui n'ouvre
  que trois routes nouvelles (`/api/auth/second-factor/verify`, `…/enrolment`,
  `…/enrolment/confirm`). TOTP RFC 6238 (±1 pas, rejeu refusé), dix codes de récupération à usage
  unique, codes faux comptés dans le verrou des mots de passe, que seule une connexion complète
  remet à zéro ; secret chiffré en AES-256-GCM sous la clé d'instance `TODO_MFA_KEY` (rotation par
  `TODO_MFA_KEY_ANCIENNES`) ; jeton porteur seulement depuis une session de moins de cinq minutes ;
  `TODO_SECOND_FACTEUR=exige|facultatif|suspendu` (`Health.secondFactor`), crochet par rôle
  `second_facteur_exige_pour` ; commande `accounts reset-second-factor <courriel>`. Servi à
  l'identique par Actix et Axum. En identité OIDC, le second facteur est **délégué au
  fournisseur** (routes en 403, `secondFactor: delegue`, pas de clé). Le secret TOTP ne passe pas
  par le `Chiffreur` (raison : ADR-009).
  - **Mesuré** : unit (dont vecteurs RFC 6238 et dix tests d'application), integration (huit
    consommations simultanées, un seul succès, pour l'activation, le pas, le code de récupération
    et la session partielle ; migration 0006 défaite puis rejouée), e2e (actix, axum, orm), visuel
    (trois goldens nouveaux : `todo-enrolement`, `todo-codes-recuperation`, `todo-code`, clé et
    codes masqués), doc vivante, oidc (routes en 403, `delegue`), conformite, fuzz, effacement,
    deploiement (clé tirée sur la cible), quatre mutants déclarés `M-SEC-K24`…`M-SEC-K26` tués.
    Témoins rouges sur copie jetable : la condition de rejeu retirée de l'`UPDATE` (integration,
    code 1), le contrat changé sans client régénéré (contrat, code 1), le golden de l'écran
    « code » remplacé (visuel, code 1), l'exigence par défaut retirée du domaine (e2e, code 1 : le compte neuf n'a plus de facteur). Le rejeu
    accepté par le seul domaine laisse l'e2e vert : la base le refuse aussi (double garde), et le
    mutant `M-SEC-K25-rejeu-1` le tue au niveau des tests.
  - **Zone** : socle intact ; code du projet : domaine (`second_facteur.rs`, `identity.rs`),
    application, adaptateur (`src/adapter/identity/second_facteur.rs`), HTTP, migration
    `0006_second_factor`, contrat 2.1.0, îlot et client généré, `harness/connexion.py` et les
    harnais qui démarrent un serveur, `deploiement/alwaysdata/deployer.sh`, `deploiement/k8s/`
    (secret `kit-mfa`), `atelier/`.
  - **Conduite** : générer `TODO_MFA_KEY` (64 hex, gardée : la perdre ferme tous les facteurs ;
    `deployer.sh` la tire sur le serveur et l'ajoute au `.env` s'il manque ; k8s : secret
    `kit-mfa`) ; prévenir les utilisateurs qu'ils enrôleront un facteur à leur prochaine connexion,
    ou régler `TODO_SECOND_FACTEUR=facultatif` le temps de prévenir ; un client d'API se
    reconnecte pour obtenir un jeton (session de moins de cinq minutes) ; un îlot ou un client qui
    lisait `AccountView` au login lit désormais `step` ; appliquer la migration 0006 ; les harnais
    du projet se connectent par `harness/connexion.py`.

- ⚠️ **SAST : verdict commun aux trois kits, front analysé, témoins par règle**. Le verdict
  `harness/sast/verdict.py` est remplacé par `harness/sast_verdict.py`, **identique** à celui de
  kit-fastapi (référence du nivellement) : échec fermé sur une règle déclarée non chargée ou chargée hors liste,
  une erreur ou un code non nul d'Opengrep, un fichier du produit non analysé, une extension
  inconnue, un `.semgrepignore`, un tri périmé ou sans raison dans `TRIAGE.md`, une ligne au tri
  pour une règle `sans_exception`. Le produit analysé devient `src/` **et** `frontend-todos/src`,
  avec `harness/sast/front.yml` (identique à kit-fastapi : HTML brut Svelte et DOM, cadre
  sans `sandbox`, accès réseau hors de `transport.ts`, lien `_blank` sans `rel`) ;
  `--disable-nosem`, aucune borne de taille, exclusions par défaut annulées. Chaque règle a ses
  témoins (`harness/sast/temoins/<règle>/`, lignes `SAST-ROUGE`) : les neuf règles Rust ont les
  leurs, celles du front sont celles de kit-fastapi. `harness/sast-autotest.sh` (dans `ci.sh`,
  environ une minute) joue Opengrep sur les témoins, puis vingt cas sur une copie jetable.
  - **Mesuré** : produit vert, 7 constats acceptés (inchangés) ; témoins verts ; autotest vert. Le
    premier passage sur le front a trouvé le mot `fetch` dans un commentaire du client généré :
    commentaire reformulé dans `frontend-todos/scripts/gen-api.mjs`, client régénéré.
  - **Zone** : code du projet (`harness/run-sast.sh`, `harness/sast_verdict.py`,
    `harness/sast/front.yml`, `harness/sast/temoins/`, `harness/sast-autotest.sh`, deux lignes de
    `ci.sh`).
  - **Conduite** : reprendre les cinq ; supprimer `harness/sast/verdict.py` ; si le front du projet
    vit ailleurs que `frontend-todos/src`, réécrire `PRODUIT` et les `paths` de `front.yml` ; écrire
    un témoin pour chaque règle ajoutée par le projet ; jouer `sast` puis `sast-autotest`, et trier
    chaque nouveau constat du front.

- ➕ **Règle P1 du gate `verify` : résidus du kit dans un projet dérivé**. `harness/residus_kit.py`,
  **identique** à kit-fastapi (portée commune aux trois kits) : un projet dont le registre Foyer
  (`PROJET.md`, `RETROFIT.md`, `RELEASE.md`) porte son origine (`Kit d'origine : kit-actix @ …`) ne
  garde aucune variable `TODO_*` dans son code, ses harnais, ses tests, son déploiement, ses images
  et son atelier (la documentation et les fichiers du socle sont hors portée). Dans le kit, sans
  registre, la règle est inopérante. Même conduite que R1 quand python3 manque.
  - **Mesuré** : kit vert ; copie jetable avec un registre d'origine : rouge, 183 variables à
    renommer (code 1) ; registre retiré : vert ; module cassé : rouge, « P1: … sort en 1 ».
  - **Zone** : code du projet (`harness/residus_kit.py`, `harness/verify.sh`).
  - **Conduite** : reprendre les deux ; la phase B (geste 1) écrit l'origine au registre, la règle
    s'arme alors : renommer les `TODO_*` au préfixe du projet (sauf dans le socle).

- ➕ **Gate `contrat` : opérations et schémas de sécurité vérifiés, témoins**. `harness/run-contract.sh`
  reprend celui de kit-fastapi : arbre monté en lecture seule, rouge si le client n'est pas
  générable, s'il ne porte pas toutes les opérations du contrat, s'il lui manque un schéma de
  sécurité lu dans `components.securitySchemes`, ou au premier octet d'écart. **Un ajout** : les
  opérations de navigation (redirections OIDC, `navigations` du client) comptent parmi les
  opérations générées ; sans elles, les deux redirections de ce kit rougiraient le gate (sans effet
  sur un kit qui n'en a pas). `harness/front-autotest.sh`, **identique** à kit-fastapi, éprouve le
  gate (dans `ci.sh`).
  - **Mesuré** : contrat vert, 18 opérations ; front-autotest vert (un octet d'écart rouge, une
    opération ajoutée au contrat rouge) ; témoin : un générateur qui oublie les navigations rouge
    (« 16 opération(s) générée(s) sur 18 », code 1).
  - **Zone** : code du projet (`harness/run-contract.sh`, `harness/front-autotest.sh`, `ci.sh`).
  - **Conduite** : reprendre les deux ; jouer `contrat` puis `front-autotest`.

- ➕ **`harness/politique_de_ligne.py` ramené à l'écart minimal avec kit-fastapi**. Mêmes
  constantes d'expressions régulières (`re.IGNORECASE`, `re.DOTALL`, `re.MULTILINE`) ; il ne reste
  d'écart que les identifiants propres à ce kit (ADR-008, SEC-K23, comparateur
  `src/bin/integration.rs`). Aucun changement de comportement : `verify` (R1) et
  `tests/harness/test_politique_de_ligne.py` verts.
  - **Zone** : code du projet. **Conduite** : rien à faire.

- ⚠️ **Journal d'accès du serveur et verdict commun des contrôles dynamiques**. Le serveur (actix
  et Axum) écrit **une ligne par réponse** sur la sortie d'erreur,
  `réponse "GET /api/todos/{id} HTTP/1.1" 200` (motif de route, jamais le chemin réel ni la
  requête : CWE-532), au lieu d'une ligne par seule réponse 5xx. `harness/dast_verdict.py`,
  **identique** à kit-fastapi, y lit les statuts : les gates `dast` et `fuzz` rougissent sur une
  5xx **et quand aucune réponse n'est lue** (échec fermé, qu'un journal à 5xx seules ne permettait
  pas : un serveur muet passait pour un serveur sans erreur). `harness/dast/verdict.py` et
  `harness/fuzz/verdict.py` gardent ce qui est propre à Rust : la panique (`panicked at`), qui
  coupe la connexion sans écrire de réponse. Les lectures du harnais en bibliothèque standard ont
  leurs tests unittest (`tests/harness/`), joués par `harness/run-tests.sh`.
  - **Mesuré** (2026-12-21) : fuzz vert, cqrs 1 583 et orm 1 190 réponses lues, aucune 5xx ; dast
    actix vert (2xx 792, 4xx 3 337) et Axum vert (2xx 418, 4xx 3 333) ; tests unittest verts ;
    `ci.sh` vert. Témoins du verdict sur le journal réel : lignes d'accès retirées → rouge « aucune
    réponse … lue » (code 1) ; une 5xx ajoutée → rouge (code 1).
  - **Zone** : code du projet (`src/http/mod.rs` : `journal_reponses` remplace `journal_5xx`,
    `ligne_de_journal` ; `src/http/axum.rs`, `src/main.rs`, `harness/dast_verdict.py`,
    `harness/dast/verdict.py`, `harness/fuzz/verdict.py`, `harness/run-tests.sh`).
  - **Conduite** : reprendre ; un projet qui lit le journal du serveur (supervision, alertes) passe
    de `réponse 5xx <code> <méthode> <motif>` à la ligne d'accès, et compte les 5xx sur le statut ;
    le volume du journal croît d'une ligne par requête.

- ➕ **Gate `atelier` : plus de faux rouge par SIGPIPE**. Sous `pipefail`, `curl … | grep -q` rougissait
  quand `grep -q` s'arrêtait au premier résultat avant que `curl` ait tout écrit (curl sort en 23) :
  le passage de `ci.sh` du 2026-12-21 a rougi sur « bandeau « retouche UX » absent » alors que la page
  était servie. Trois vérifications de `harness/e2e-atelier.sh` passent à `grep … >/dev/null`, comme
  kit-fastapi et la règle déjà écrite dans `harness/verify.sh`.
  - **Zone** : code du projet (`harness/e2e-atelier.sh`). **Conduite** : reprendre.

- ➕ **Gate `oidc` sur les deux adaptateurs HTTP**. `harness/e2e-oidc.sh` ne jouait le parcours
  délégué (Keycloak) que sur actix ; il le joue maintenant sur actix **puis** Axum
  (`TODO_HTTP`), comme kit-fastapi sur FastAPI et Starlette : base remise à zéro et Keycloak relancé
  (même royaume) entre les deux passages, et une vérification que le journal annonce l'adaptateur
  attendu. Rien de retiré du parcours actix.
  - **Mesuré** (2026-12-22) : vert, 33 vérifications sur chaque adaptateur (66 en tout). Témoin :
    serveur lancé en actix pendant le passage « axum » → rouge, « adaptateur HTTP servi : axum ».
  - **Zone** : code du projet (`harness/e2e-oidc.sh`, une ligne de `ci.sh`).
  - **Conduite** : reprendre ; le gate dure environ deux fois plus longtemps.

## 2026-12-02

- ⚠️ **Le code tient le contrat écrit en conception** (#90 ; `skills/contrat-api.md`, éléments 0,
  1 et 4). Jusqu'ici, rien ne vérifiait que le back servait `openapi/todos.openapi.json` : la route
  `DELETE /api/auth/me` (effacement du compte) était servie sans être au contrat, ainsi que le
  champ `protection` de la santé. Désormais :
  - routes et DTO annotés par **utoipa 6** (MIT OR Apache-2.0) ; `src/http/contrat.rs` assemble le
    spec généré ; les réponses de succès sont des types (`TodoList`, `Deleted`, `Health`,
    `AuthConfig`, `TokenView`, `LogoutResult`, `Erased`) au lieu de `json!`, même JSON ;
  - `tests/contrat.rs` (gate `unit`) : le spec généré a la **forme** du fichier (ni textes ni
    exemples), toute route enregistrée dans `src/http/` est au contrat ou dans
    `openapi/hors-contrat.txt` avec sa raison, toute route du contrat est servie ;
  - nouveau gate **`conformite`** (`bash harness/run-conformite.sh`, dans `ci.sh`) : Schemathesis
    (image épinglée par empreinte) joue le contrat contre le serveur réel ; rouge sur un code non
    documenté, un corps non conforme, une 5xx, ou sans rapport (environ 40 s) ;
  - contrat **amendé** pour décrire ce qui était déjà servi : `DELETE /api/auth/me`
    (`eraseAccount`, schémas `EffacementInput` et `Erased`), `Health.protection`, champs toujours
    présents marqués obligatoires (`Health`, `Error`, `ErrorList`) ; un exemple par schéma ;
  - `gen-api.mjs` génère tous les verbes et paramètres, lit `OPENAPI_CONTRAT`, et échoue sur une
    opération qu'il ne sait pas générer ; `api.ts` gagne `eraseAccount`.
  - **Zone** : code du projet (aucun fichier du socle).
  - **Conduite** : reprendre `src/http/contrat.rs`, `tests/contrat.rs`, `openapi/hors-contrat.txt`,
    `harness/run-conformite.sh`, la ligne de `ci.sh` et la dépendance `utoipa` ; annoter chaque
    route du projet ; jouer `run-tests.sh` : chaque écart nommé se corrige dans le code, ou
    s'écrit au contrat par une décision tracée. Le contrat n'est jamais régénéré depuis le code.
- ➕ **`trace-sec` reconnaît la série `SEC-Kxx`**, réservée aux exigences d'un kit.
  - **Zone** : socle (`harness/trace_sec.py`, `socle.sha256`).
  - **Pourquoi** : un kit qui porte son modèle de menaces ne doit pas croiser la numérotation
    `SEC-xxx` du projet. Les identifiants à trois chiffres sont lus comme avant.
  - **À faire** : reprendre le socle.

- ➕ **Gate `trace-sec` : chaque exigence `SEC-xxx` citée par un test.**
  - **Zone** : *socle* pour `harness/trace_sec.py` ; *code du projet* pour
    `harness/run-trace-sec.sh` (dossiers de tests réglables) et sa ligne dans `harness/ci.sh`.
  - **Pourquoi** : les fonctionnalités se retrouvaient citées dans le code, les exigences de
    sécurité jamais. Le gate rougit si un test cite une exigence inconnue, si une exigence de la
    story n'a aucun test, et avant promotion si une exigence n'a ni test ni dispense motivée.
  - **À faire** : reprendre les deux fichiers et la ligne de `ci.sh` ; citer l'identifiant dans
    chaque test `@security` existant, ou motiver dans `docs/conception/sec-hors-test.md`.
    Sans `docs/conception/`, le gate se dit « non joué ».
- ➕ **Sous-agent `foyer-gardien-de-tags`** (`.claude/agents/`). Code du projet. Le pilote
  l'appelle à la fin du rouge puis au bleu ; rien à faire d'autre que reprendre le fichier.

## 2026-11-30 (dans `main` par #72 et #84)

- 🔒 **jsonwebtoken 9 → 10.4** (#80, CVE-2026-25537, confusion de type ; montée validée par le PO
  le 2026-11-30) : `Cargo.toml` choisit le moteur cryptographique `rust_crypto` (pur Rust, sans
  compilateur C), qui devient obligatoire en 10. `src/adapter/oidc.rs` est inchangé. La 12 existe,
  non reprise : la faille est corrigée en 10.
  - **Zone** : code du projet (`Cargo.toml`, `Cargo.lock`).
  - **À faire** : si le projet vérifie des jetons d'identité, monter jsonwebtoken et la ligne
    `features`, puis rejouer les gates `oidc` et `e2e`.
- ➕ **Lint en rapport de jalon** (#56) : `bash harness/run-lint.sh`, ajouté à `ci.sh`, jamais
  bloquant ; clippy (image `todo-kit-rust-lint:local` (`docker/lint.Dockerfile`), JSON de cargo) ; rapport dans `harness/rapports/lint/`, à trier en gate review
  (9 constat(s) au premier passage, le 2026-11-30).
  - **Zone** : code du projet.
  - **À faire** : facultatif ; reprendre le script, puis trier le rapport au seuil CyFun visé.
- ➕ **Gate `plancher`** (#56) : `bash harness/run-plancher.sh`, ajouté à `ci.sh`. Secrets par
  Gitleaks (bloquant ; `harness/gitleaks.toml` n'exclut que les dossiers jamais versionnés), SBOM
  CycloneDX du back et du front par Trivy, depuis les verrous (bloquant s'il est vide), rattachés
  au commit ; analyse des dépendances (SCA) en rapport de jalon, jamais bloquante. Rapports dans
  `harness/rapports/plancher/`, ignorés par git, à archiver par la CI avec chaque version.
  - **Zone** : code du projet (la liste des verrous, en tête du script, est celle du projet).
  - **À faire** : reprendre le script, `harness/gitleaks.toml` et la ligne de `.gitignore` ;
    adapter `VERROUS_BACK` et `VERROUS_FRONT` ; jouer le gate, puis trier son rapport SCA.
- 🔒 **rustls 0.23.46** (2026-11-30) : 2 failles moyennes et 3 basses, corrigées dans la même
  branche (`cargo update -p rustls`). jsonwebtoken 9 → 10 (une faille moyenne) est une montée
  majeure : rapport de jalon, à trier en gate review, pas une livraison de routine.
  - **Zone** : code du projet (`Cargo.lock`).
- 🔒 **Image livrée scannée** (#56) : le gate `k8s` scanne `kit-actix:k8s` par Trivy avant de la
  charger dans le cluster ; rouge sur une faille critique ou haute qui a un correctif. Exception
  datée dans `deploiement/k8s/trivyignore.yaml` : CVE-2026-84782 (libssl3 de la base distroless,
  non atteignable, TLS par rustls ; Debian corrigé, distroless pas encore), jusqu'au 2026-12-30.
  - **Zone** : code du projet (`harness/e2e-k8s.sh`, `deploiement/k8s/trivyignore.yaml`).
  - **À faire** : reprendre le scan ; à l'expiration de l'exception, monter l'épingle
    `RUNTIME_IMAGE` de `versions.env` sur la base corrigée.
- 🔒 **Îlot : vite 6.4.6, devalue 5.9.4, source-map-js 1.3.0** (2026-11-30). Le gate `plancher` y a
  relevé 6 failles hautes, 5 moyennes et 2 basses, corrigées dans la même branche.
  - **Zone** : code du projet (`frontend-todos/package-lock.json`).
  - **À faire** : `npm update vite devalue source-map-js --package-lock-only` dans l'îlot, puis
    les gates `contrat` et `visuel`.

- ➕ **Règle K1 du gate `verify` : le socle est vérifié** (#70). `socle.sha256` garde l'empreinte
  des fichiers de `socle.txt` ; `verify` signale un fichier du socle modifié, ou listé sans
  empreinte. `harness/socle.sh` vérifie, ou régénère (dans le kit seulement). `.gitattributes` fixe
  les fins de ligne en LF.
  - **Zone** : socle (`harness/socle.sh`, `socle.txt`, `socle.sha256`) et code du projet (la règle
    dans `verify`, `.gitattributes`).
  - **À faire** : reprendre ces fichiers et la règle ; puis, pour chaque fichier du socle que le
    projet a modifié, choisir : le rendre au kit, ou le sortir du socle par ADR du projet.

- 🔒 **Atelier : identifiants du terminal absents des journaux.** ttyd écrivait, au niveau
  « notice », l'identifiant et le mot de passe du terminal (en base64) dans son journal, que la vue
  « journaux » de l'atelier montre.
  - **Zone** : code du projet (`atelier/images/agent.Dockerfile`, `harness/e2e-atelier.sh`).
  - **À faire** : si l'atelier a été copié, ajouter `-d 3` à la commande `ttyd` de l'image de
    l'agent, reconstruire l'image, et changer le mot de passe du terminal s'il a pu être vu.
- 🔒 **Atelier : réseau sortant de l'agent borné** (#74). L'agent n'est plus que sur des réseaux
  internes ; sa seule sortie est le service `sortant` (tinyproxy, Alpine épinglée), qui n'admet que
  les domaines de `atelier/sortant/liste-blanche.txt`, en HTTPS sur 443. Le gate `atelier` le prouve
  depuis le conteneur de l'agent : domaine permis, domaine hors liste refusé (403), imitation par
  suffixe refusée, aucune route sans le mandataire.
  - **Zone** : code du projet (`atelier/sortant/`, `atelier/compose.yml`, `harness/e2e-atelier.sh`).
  - **Pourquoi** : le jeton du modèle est dans la mémoire de l'agent ; une injection de prompt
    pouvait l'envoyer n'importe où.
  - **À faire** : si l'atelier a été copié, reprendre ces fichiers ; ajouter à la liste blanche le
    domaine d'un autre fournisseur de modèle si l'agent en utilise un.
  - **Limites** : le filtre porte sur le nom d'hôte, pas sur l'usage (un `npm publish`, un envoi
    vers un autre compte du fournisseur restent possibles) ; OpenCode n'est pas prouvé à travers.

- ➕ **Palier régulé : DPoP pour tous les clients, sans mTLS** (amendement proposé de l'ADR-003, à
  valider). Aligné sur l'identité sans PKI de Sluis (ADR-042) : jetons liés par DPoP, client
  authentifié par `private_key_jwt`. *Code du projet* : rien à reporter tant que le palier régulé
  n'est pas engagé ; un projet qui l'engage suit l'ADR amendé.
- 🔒 **`verify.sh` laissait passer des violations** (G1 secret en dur, G2, G3 compte posé par
  migration, H1 pureté des couches). Sous `pipefail`, `… | grep -q` faisait conclure à l'absence
  selon le minutage. *Code du projet* : `harness/verify.sh`. Conduite : reprendre le fichier, ou
  remplacer chaque `| grep -q…` par `| grep … >/dev/null`, puis rejouer le gate.

- ➕ **L'atelier démarre enfin, et il objective l'architecture** (#73, gate `atelier` #62). Il
  n'avait jamais tourné : le front visait `frontend-site/` (absent) avec `astro dev`, le lanceur
  était cité sans exister, `node_modules` appartenait à root, l'agent ne chargeait aucune consigne.
  - *Code du projet* : `atelier/` (composition, `lancer.sh`, `garde.sh`, image du front, page de
    pilotage), `frontend-todos/index.html` et `vite.atelier.config.mjs` (le build de production ne
    change pas), `CLAUDE.md` (pointeur vers `AGENTS.md`), section « Dans l'atelier » d'`AGENTS.md`,
    `harness/e2e-atelier.sh`.
  - Conduite : un projet dérivé qui utilise son atelier reprend ces fichiers ; sinon, rien à faire.
- ➕ **Gate `architecture` et deux verrous** (#73). `harness/architecture.sh` vérifie le sens des
  dépendances entre couches et un test par cas d'usage, avec un cliquet sur les écarts hérités
  (`harness/architecture-ecarts.txt`) ; hook `Stop` de Claude Code (`.claude/settings.json`,
  `harness/hooks/fin-de-tour.sh`) et hook `pre-commit` (`harness/hooks/`).
  - *Code du projet*. Conduite : copier ces fichiers, lancer `bash harness/architecture.sh` ; un
    projet qui a fait évoluer ses couches liste ses écarts actuels dans
    `harness/architecture-ecarts.txt`, puis les résorbe, sans en ajouter.
- ➕ **UI Foyer v0 : piloter le pilote depuis la page de l'atelier** (#78, gate `ui-foyer`). Journal
  d'événements `.foyer/evenements.jsonl` (`harness/evenement.sh`, liste fermée, sans texte libre),
  écrit par les hooks de Claude Code (`harness/hooks/journal-claude.sh`), par les gates de
  `harness/ci.sh` et par l'agent ; validé par le service `garde` (`atelier/pilote-etat.mjs`) en
  `atelier/etat/pilote.json` ; panneau du pilote et boutons de commande dans la page. Le dépôt
  Foyer est monté en lecture seule sur `/foyer` (`FOYER_DEPOT`, trouvé par `lancer.sh`) ; commandes
  `/foyer-*` et sous-agents `foyer-*` du projet en fins pointeurs. `AGENT_HARNAIS=shell` pour un
  terminal sans modèle.
  - *Code du projet* : `.claude/`, `harness/evenement.sh`, `harness/hooks/journal-claude.sh`,
    `harness/ci.sh`, `harness/e2e-ui-foyer.sh`, `harness/visual/ui-foyer.mjs`, `atelier/`,
    `.gitignore`. Conduite : reprendre ces fichiers avec l'atelier ; garder le dépôt Foyer à côté
    du projet (`../foyer`) ou le désigner par `FOYER_DEPOT`.
- ➕ **La maquette cliquable : front seul, sur le contrat simulé** (`bash atelier/lancer.sh
  --maquette`, gate `maquette`). Profils compose `complet` (base et back réels) et `maquette`
  (service `simulation`, Prism 5.15.10 épinglé, qui sert le contrat et ses exemples). Le relais de
  Vite tient une session fictive en maquette. Le contrat gagne des exemples fictifs (`example` sur
  `AuthConfig`, `AccountView`, `TodoView`, `TodoList`) ; le client généré ne change pas.
  - *Code du projet* : `atelier/` (composition, lanceur, garde, page), `frontend-todos/vite.atelier.config.mjs`,
    `openapi/`, `harness/e2e-maquette.sh`, `harness/ci.sh`. Conduite : reprendre ces fichiers avec
    l'atelier, et écrire les exemples de son propre contrat en conception (données fictives).
- ➕ **Le périmètre de la retouche UX est tenu** (#73, décision du PO : `skills/ADR-retouche-ux.md`
  de Foyer). L'atelier retouche l'îlot ; toucher le contrat, le domaine, l'application ou les
  migrations est un arbitrage. `harness/perimetre.sh` compare ces zones à leur empreinte d'entrée
  en session ; le voyant passe à « arbitrage », et dans l'atelier (`FOYER_ATELIER=1`) le hook `Stop`
  refuse la fin de tour et le hook `pre-commit` refuse le commit. Modèle de demande :
  `docs/demandes-domaine/MODELE.md`. Bandeau de la page : « Retouche UX ».
  - *Code du projet* : `harness/perimetre.sh`, `harness/hooks/`, `atelier/` (garde, composition,
    lanceur, page), `docs/demandes-domaine/`. Conduite : reprendre ces fichiers avec l'atelier ;
    hors atelier, rien ne change (le périmètre ne s'applique pas).
- ➕ **`KIT_K8S=0` saute le gate `k8s` dans `harness/ci.sh`** (*socle* : non ; *code du projet* :
  `harness/ci.sh`, `AGENTS.md`). Sur un poste sans k3d, la CI s'achève alors en « k8s non joué »,
  jamais en vert complet. Défaut inchangé : le gate est joué. Un projet qui vise Sluis le garde.

- 🔒 **Sonde de vie du gate `k8s` sur `/api/health`, mémoire portée à 256 Mi** (#57).
  - **Zone** : code du projet (`deploiement/k8s/`, `harness/e2e-k8s.sh`).
  - **Pourquoi** : à 128 Mi, le pod était tué pendant l'effacement (hachage Argon2id sur 8 workers).
    Un pod qui redémarre en boucle est une indisponibilité.
  - **À faire** : reporter la limite et la sonde dans tout projet qui déploie sur k3s.
- 🔒 **`deployer.sh` refuse un `ALWAYSDATA_SITE` qui ne désigne aucun site** (#41).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `faux-hebergeur.py`). La répétition locale
    (`harness/repeter-deploiement.sh`) gagne aussi son scénario : code du projet.
  - **Pourquoi** : un numéro de site inexistant faisait échouer le redémarrage une fois la base et
    l'utilisateur créés, et laissait l'hébergeur à moitié configuré.
  - **À faire** : remplacer les fichiers du socle. Aucune migration.

## 2026-11-29

- ⚠️ **Comptes, protection par personne, gates de secrets, k3s par zone, atelier** (135e723,
  ADR-002 à 007).
  - **Zone** : code du projet.
  - **Ce qui casse** : les migrations 0002 à 0004 ajoutent les comptes et le propriétaire de chaque
    tâche, et élargissent les colonnes protégées. Le titre et le courriel deviennent chiffrés par
    personne, et toute l'API demande une authentification.
  - **Conduite** :
    - avant : sauvegarde de la base, et décision du projet sur le propriétaire des données
      existantes ;
    - pendant : jouer les migrations par l'outil `migrate`, jamais à la main ;
    - après : rejouer les gates `integration`, `e2e` et effacement ;
    - retour arrière : par les migrations `.down.sql` et la sauvegarde.
  - Un projet sans comptes peut ne reprendre que les gates de secrets et le déploiement k3s.

## 2026-11-18

- ➕ **Création de la base et du site par l'API de l'hébergeur, retour arrière par `revenir.sh`**
  (aaaeada, #44).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `revenir.sh`, `faux-hebergeur.py`) et code du
    projet (`deployer.sh`).
  - **À faire** : remplacer le socle, puis reporter dans `deployer.sh` l'appel aux gestes communs.
- ➕ **Smoke public allégé et espacé** (073a64d) : profil `E2E_PROFIL=public` du smoke. Code du
  projet.
- ⚠️ **Déploiement sur hébergement infogéré, migrations tracées, login sans privilège** (55673b6).
  - **Zone** : code du projet.
  - **Ce qui casse** :
    - les migrations sont désormais embarquées et tracées (`sqlx::migrate!`), et aucun harnais
      n'exécute plus de SQL à la main ;
    - le serveur refuse de démarrer sans `DATABASE_URL` ;
    - le gate `integration` échoue si le login est superutilisateur, `BYPASSRLS` ou `CREATEROLE`.
  - **Conduite** :
    - avant : créer un login sans privilège, et jouer `migrate up` sur une copie de la base
      existante, pour vérifier que les migrations déjà appliquées à la main passent ;
    - après : rejouer `integration` ;
    - retour arrière : l'ancienne version du binaire, sans migration.

## 2026-11-16

- 🔒 **Ports du harnais sur `127.0.0.1`, serveur visuel arrêté** (7411cdd, #28).
  - **Zone** : code du projet (harnais).
  - **Pourquoi** : PostgreSQL et OpenBao en mode dev étaient publiés sur toutes les interfaces, avec
    le mot de passe de test et le jeton racine.
  - **À faire** : reporter dans tout projet qui joue le harnais sur une machine en réseau.

## 2026-11-14

- ➕ **Port `Chiffreur` et quatre variantes de mesure** (ca81ac2, #28). Module désactivé par défaut.
  Code du projet.
- ➕ **Ordre déterministe du gate visuel, port de PostgreSQL réglable** (83dee57, #28). Code du
  projet.
