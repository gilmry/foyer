# Journal des évolutions — kit-fastapi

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

- 🔒 **Agents : `mcp` 1.30.0, et `pydantic` 2.11.10 qu'il exige** (huit avis, dont quatre hauts). Non atteignable : le kit n'utilise que la session en mémoire du SDK, sans transport
  HTTP ni WebSocket, et ne se connecte qu'à son propre serveur. Un projet qui monte le transport
  HTTP est concerné, et doit lire GHSA-w4fh-qvv9-3v23 : la vérification du destinataire d'un jeton
  reste à activer (`validate_token_resource`).
  - **Zone** : code du projet (`requirements.txt`, `requirements-agents.txt`, les trois verrous).
    `pydantic` part chez l'hébergeur ; `mcp`, non. Nouvelle dépendance transitive des agents :
    `pyjwt`, amenée par `mcp`.
  - **Conduite** : reprendre les deux versions, `bash docker/verrouiller.sh`, reconstruire les
    images `todo-kit-fastapi:local` et `todo-kit-fastapi-agents:local`, jouer `bash harness/ci.sh`.

- 🔒 **Tests : `pytest` 9.0.3** (GHSA-6w46-j5rx-g56g, moyenne). Non atteignable en pratique : la
  faille demande un autre utilisateur local sur `/tmp`, et les tests tournent dans un conteneur
  jetable. Outil de test, jamais livré. Aucune version 8 corrigée.
  - **Zone** : code du projet (`requirements-dev.txt`, verrous de test et d'agents).
  - **Conduite** : reprendre la version et les verrous, reconstruire les images.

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

## 2026-12-22

- ➕ **Gate `chiffrement` : plus de faux rouge sur un poste chargé** (`harness/e2e-chiffrement.sh`) : le
  cache de la variante `openbao-cache` dure 30 s au lieu de 4. Entre la mise en cache et la relecture,
  les contrôles et l'arrêt d'OpenBao dépassaient 4 s sous charge : 503 au lieu de 200. Témoin : 6 s
  de lenteur ajoutées exprès rougissent à 4 s, pas à 30 s. Le gate dure environ 26 s de plus.
  - **Zone** : code du projet. **Conduite** : reprendre le fichier.

- ➕ **La migration attend une base tout juste joignable** : `app.migrate` réessaie la connexion
  pendant 30 s (une par seconde, `connect_timeout=5`), comme le pool de `kit-actix`. Un pod neuf
  dont les règles réseau ne sont pas encore posées, ou une base remontée, refusait les premières
  connexions ; le Job de migration du gate `k8s` échouait alors ses quatre essais après une
  reconstruction, sous charge. Le message d'échec reste sans détail.
  - **Zone** : code du projet (`app/migrate.py`). **Conduite** : facultatif ; une base vraiment
    absente fait échouer la migration 30 s plus tard qu'avant.

- ➕ **Écran de connexion déléguée dans l'îlot** (ADR-006, comme `kit-actix`) : `Todos.svelte` lit
  `authConfig` ; sous `oidc`, un bouton « Se connecter » suit la navigation `oidcStart` du client
  généré, sans mot de passe ni inscription ; les retours en échec (`#connexion-refusee`,
  `#connexion-indisponible`) donnent un message sans détail ; la déconnexion suit `endSessionUrl`
  chez le fournisseur. Le lien « Créer un compte » n'apparaît plus si l'inscription est fermée.
  Le gate `oidc` rejoue l'écran dans Chromium (`harness/visual/oidc.mjs`, captures dans
  `harness/rapports/oidc/`).
  - **Zone** : code du projet (`frontend-todos/src/Todos.svelte`, `public/todos-island/`,
    `harness/e2e-oidc.sh`). **Conduite** : facultatif ; un îlot du projet qui garde son formulaire
    reprend le choix d'écran sur `authConfig` s'il adopte l'identité déléguée. Sous inscription
    fermée (défaut), le lien d'inscription disparaît.

- ➕ **Gate `k8s` : le kit sur un k3s jetable monté comme Sluis** (ADR-007, reprise de l'ADR-004 de
  `kit-actix`) : `deploiement/k8s/` (zones Kustomize `kit-production` et `kit-confiance`, CNPG et
  OpenBao raft par Helm, versions épinglées) et `harness/e2e-k8s.sh`. Image d'exécution distroless
  Python (Debian 13, Python 3.13 des paquets, uid 65532, sans shell), dépendances installées depuis
  le verrou par `construire.sh` ; scan Trivy sans exception (`trivyignore.yaml` vide). Le gate
  vérifie la seconde barrière sous CNPG (login ni superutilisateur ni `BYPASSRLS`, politique forcée,
  rien sans propriétaire), au déploiement et après la reconstruction totale. `harness/ci.sh` le joue ;
  `KIT_K8S=0` le saute et l'écrit « non joué ». Le gate `oidc` entre aussi dans `ci.sh`.
  - **Zone** : code du projet (`deploiement/k8s/`, `harness/e2e-k8s.sh`, `harness/ci.sh`).
    **Conduite** : facultatif ; obligatoire si le projet vise Sluis. Le poste demande k3d, kubectl,
    helm, jq et environ 2,5 Go de mémoire ; sinon `KIT_K8S=0`.

- ➕ **Identité déléguée par OpenID Connect** (ADR-006, comme `kit-actix`) : `TODO_IDENTITE=oidc`
  confie la connexion à un fournisseur (code d'autorisation, PKCE S256, état en empreinte à usage
  unique, nonce, jeton d'identité vérifié par joserfc 1.8.0, BSD-3-Clause), sur FastAPI **et**
  Starlette. Le compte délégué est désigné par (émetteur, sujet), jamais rattaché par son courriel ;
  mot de passe, inscription et second facteur répondent 403, `/api/health` rapporte
  `secondFactor: delegue`, la déconnexion rend `endSessionUrl`. Exigences SEC-K46 à SEC-K49, cinq
  mutants déclarés, gate `oidc` (`harness/e2e-oidc.sh`, Keycloak de dev, fournisseur suspendu par
  `docker pause`). Contrat : `GET /api/auth/config`, `/api/auth/oidc/start`,
  `/api/auth/oidc/callback` ; le générateur du client range les opérations qui redirigent dans
  `navigations`.
  - **Zone** : code du projet (`app/`, migration `0007_identite_deleguee`, contrat, client généré,
    `frontend-todos/scripts/gen-api.mjs`, `harness/run-contract.sh`). **Conduite** : facultatif ;
    sous `interne` (défaut), rien ne change hormis la migration `0007` (colonnes nullables, table
    `oidc_requests`), à jouer par `python -m app.migrate up`.

## 2026-12-20

- ➕ **Second facteur sous la protection par personne : secret de l'instance** (ADR-003 §3,
  ADR-005 §10, alignement des trois kits sur l'ADR-009 de `kit-actix`) : le secret TOTP reste chiffré
  sous `TODO_MFA_KEY` (compte en donnée associée, rotation par `TODO_MFA_KEY_ANCIENNES`), il ne passe
  pas par le `Chiffreur` ; l'effacement le supprime avec le compte (`ON DELETE CASCADE`, vérifié par
  le gate `effacement`).
  - **Zone** : documentation. **Conduite** : aucune ; `TODO_MFA_KEY` reste exigée sous
    `par-personne`.
- ➕ **Atelier : le back redémarre** (`e2e-atelier.sh` rouge, « le back ne répond pas ») : deux
  causes. Le gate ne demandait plus le profil `complet` depuis l'arrivée de la maquette (ni base ni
  back démarrés) ; il le demande, comme `atelier/lancer.sh`. Et le back n'avait pas de
  `TODO_MFA_KEY` depuis le second facteur obligatoire : il en tire une au démarrage de son conteneur
  (données fictives, aucune clé dans le dépôt). Le gate affiche le journal du back quand il rougit.
  - **Zone** : `atelier/compose.yml`. **Conduite** : reprendre le fichier ; un conteneur recréé fait
    réenrôler le second facteur des comptes fictifs.
- ➕ **Lint ramené sous son niveau de `main`** : les constats de ruff ajoutés par le nivellement
  sont corrigés (imports, f-strings, variables inutilisées) ; les routes FastAPI déclarent leurs
  dépendances en `Annotated` (`Pers`, `Identite`…) au lieu d'appels dans les valeurs par défaut.
  Contrat servi inchangé (C1). Restent, à l'identique de `kit-actix`, les constats de
  `harness/secrets/`.
  - **Zone** : `app/http/api.py`, harnais, tests. **Conduite** : aucune ; une route nouvelle d'un
    projet suit le modèle `Annotated` (la forme `= Depends(...)` reste acceptée par FastAPI).
- ➕ **Maquette : chaque réponse de succès du contrat porte son exemple** (`harness/exemples_contrat.py`,
  étape 0 du gate `maquette`, avec son témoin : le contrat privé de ses exemples est refusé). Sans
  exemple, Prism inventait une réponse depuis le schéma.
  - **Zone** : contrat du projet. **Conduite** : donner un `example` à chaque réponse 2xx (sur le
    média ou sur le schéma cité) avant de jouer la maquette.
- ➕ **Restauration de la sauvegarde métier après perte totale** (ADR-005 §13) : le gate
  `effacement` joue OpenBao en mode serveur, l'application par AppRole, la rotation née dans le
  dépôt, puis une étape 6 : OpenBao, base métier et coffre perdus, tout se reconstruit depuis les
  deux sauvegardes, le dépôt et une seule clé age de secours (`coffre-serveur.sh reconstruire`,
  `relever-version`) ; les personnes se reconnectent par leur courriel, une personne effacée le
  reste.
  - **Zone** : exploitation du projet. **Conduite** : sauvegarder le coffre de clés avec son
    journal, à part de la base métier ; ne jamais restaurer la base métier sans un coffre au moins
    aussi récent (ou corrigé par `replay-journal`).
- ➕ **OpenBao serveur et AppRole de bout en bout** (ADR-005 §11, gate `coffre-serveur`, dans
  `ci.sh`) : amorçage depuis le dépôt, politique de moindre privilège, accès coupé → 503 dès la
  requête suivante, redémarrage scellé → 503. L'adaptateur OpenBao se reconnecte seul quand son
  jeton AppRole a expiré (un refus 401 ou 403, une seule nouvelle connexion, puis 503) ; échéance
  du jeton à 80 % de son bail. 🔒 Une connexion AppRole refusée (secret-id détruit, OpenBao répond
  400) rendait 500 : elle rend 503 et vide le cache (`SEC-K41`, `tests/unit/test_openbao_approle.py`).
  - **Zone** : socle d'exploitation, `app/adapter/protection/chiffreurs.py`. **Conduite** : en
    production, amorcer OpenBao par `harness/secrets/coffre-serveur.sh amorcer`, servir
    l'application avec `.secrets/openbao-app.env` ; retirer `OPENBAO_JETON`.
- ➕ **Clé maîtresse née dans le dépôt, SOPS et age** (ADR-005 §12, gate `restauration-cle`, dans
  `ci.sh`) : `harness/secrets/` repris de `kit-actix` à l'identique (seul le nom de la clé change),
  image `todo-kit-secrets:local` (`ensure_secrets_image`), clé d'index `kit-fastapi-index` posée
  aussi dans l'OpenBao de développement ; `.secrets/` ignoré par git.
  - **Zone** : outillage du projet. **Conduite** : créer la clé maîtresse (`cle-maitresse.sh creer`)
    pour au moins deux détenteurs, deux clés age chacun ; ne jamais versionner `.secrets/`.
- ⚠️ **Index aveugle du courriel** (ADR-005 §9, point 11 de l'ADR-002 de `kit-actix`) : sous
  `par-personne`, le courriel est chiffré sous la clé de sa personne et retrouvé par un HMAC calculé
  par OpenBao (clé `<OPENBAO_CLE>-index`, type hmac, `OPENBAO_CLE_INDEX`) ; un compte dont la clé
  est détruite est introuvable, même restauré d'une sauvegarde. Migration `0006` (`email` en
  `TEXT`, colonne `email_index` unique). Le port de persistance des comptes devient `AccountStore`
  (`find_by_index`, `add(compte, index)`, `set_email`, `index_of`), enveloppé par
  `ComptesProteges` ; `protect-existing` et `renew-keys` réécrivent aussi le courriel. Exigence
  `SEC-K44`.
  - **Zone** : code du projet. **Conduite** : jouer la migration `0006` ; un dépôt de comptes propre
    au projet implémente `AccountStore` au lieu d'`AccountRepository` (rechercher par
    `email_index`) ; toute requête SQL du projet qui cherche un compte par `accounts.email` passe
    par le dépôt (sous `par-personne`, la colonne est chiffrée). Aux nouveaux standards : créer la
    clé d'index dans OpenBao (`cle-maitresse.sh` la porte), puis `protect-existing`.
- ➕ **Protection par personne et effacement cryptographique** (ADR-005, foyer#59, contrat commun
  avec `kit-actix`) : `TODO_PROTECTION=par-personne` chiffre le titre sous la clé de son
  propriétaire, enveloppée par OpenBao dans un coffre de clés séparé ; `DELETE /api/auth/me`
  (`eraseAccount`) détruit les clés puis le compte ; commandes `erase`, `protect-existing`,
  `renew-keys`, `rewrap`, `replay-journal`, `purge-journal` ; 503 quand le service de clés manque.
  Gates `chiffrement` et `effacement` dans `ci.sh`, exigences `SEC-K40` à `SEC-K43`. Migration
  `0005` : le titre passe en `TEXT`. `AccountRepository.delete` est ajouté au port.
  - **Zone** : code du projet. **Conduite** : le défaut `clair` ne change rien au comportement ;
    jouer la migration `0005` ; un dépôt d'`AccountRepository` propre au projet reçoit `delete`.
    Pour les nouveaux standards : un coffre de clés (`python -m app.migrate --cles up`), OpenBao et
    son AppRole, puis `protect-existing`. Non livrés ici : mode serveur d'OpenBao prouvé,
    restauration de la clé maîtresse (SOPS, age), index aveugle du courriel (ADR-005, points ouverts).
  - La répétition de déploiement lit le nombre de migrations et la dernière dans le dépôt, au lieu
    de les écrire en dur : une migration nouvelle du projet ne la rougit plus.
- ⚠️ **La doc vivante devient bloquante** : `harness/run-demo.sh` entre dans `ci.sh`, comme dans
  les autres kits. Un parcours de référence qui ne se rejoue plus rougit la CI.
  - **Zone** : code du projet. **Conduite** : reprendre la ligne de `ci.sh` ; si le parcours du
    projet ne passe pas, le réparer avant d'adopter la ligne (le rendre bloquant d'abord, puis le
    vert, jamais une ligne commentée).
- ➕ **Maquette cliquable** (#82 de Foyer) : `bash atelier/lancer.sh --maquette` monte l'atelier sans
  base ni back, l'îlot sur l'API simulée par Prism depuis `openapi/todos.openapi.json` et ses
  exemples (image épinglée par empreinte) ; le relais de Vite tient une session fictive en deux
  temps (mot de passe, puis code). Gate `maquette` (`harness/e2e-maquette.sh`, dans `ci.sh`), sur
  une copie jetable du kit. Les exemples du contrat ont un courriel en `.invalid`.
  - **Zone** : code du projet. **Conduite** : reprendre `atelier/` (compose, garde, lancer, page),
    `frontend-todos/vite.atelier.config.mjs` et le gate ; chaque schéma de réponse du contrat du
    projet doit porter un exemple, sans donnée réelle.
- ➕ **Le voyant de l'atelier ne rougit plus sur le rapport de C1** (`harness/verify.py`,
  `atelier/garde.sh`). C1 écrit les opérations à servir dans `a-servir.txt` ; sous l'atelier,
  l'arbre est monté en lecture seule et l'écriture échouait, d'où un voyant rouge sur un kit sain.
  `C1_RAPPORTS` désigne un autre dossier ; le garde y met le rapport, à côté du verdict.
  - **Zone** : code du projet. **Conduite** : reprendre les deux changements.
- ➕ **Gitleaks n'analyse plus le bytecode Python** (`harness/gitleaks.toml` : `__pycache__/` rejoint
  `node_modules/` parmi les sorties exclues). Un `.pyc` resté sur le poste recopiait une chaîne
  annotée `gitleaks:allow` dans sa source, sans l'annotation, et rougissait `plancher`.
  - **Zone** : code du projet. **Conduite** : reprendre la ligne.

- ➕ **ESLint des îlots, au jalon (foyer#85)**, repris de kit-actix à l'identique.
  `harness/run-lint.sh` joue aussi ESLint 10 sur `frontend-todos/` (eslint-plugin-svelte,
  typescript-eslint sans typage, règles recommandées ; le client généré n'est pas relu), par
  `harness/lint-front.sh` : image node épinglée, sources copiées dans le conteneur, `npm ci` du
  verrou, JSON d'ESLint converti en SARIF sans dépendance (`frontend-todos/scripts/eslint-sarif.mjs`).
  Rapport `harness/rapports/lint/eslint.sarif`, jamais bloquant (réseau requis pour `npm ci`).
  - **Mesuré** : 0 constat sur l'îlot du kit ; témoin (variable inutilisée, `any`, `debugger`) :
    3 constats au rapport, sortie 0. Le gate `plancher` reste vert.
  - **Zone** : code du projet (`frontend-todos/package.json` et son verrou : six dépendances de
    développement, `frontend-todos/eslint.config.mjs`, `frontend-todos/scripts/eslint-sarif.mjs`,
    `harness/lint-front.sh`, une ligne de `harness/run-lint.sh`). Ces trois fichiers sont les mêmes
    dans les trois kits.
  - **Conduite** : reprendre les fichiers et les dépendances (`npm install`) ; trier les constats
    en gate review ; les règles propres au projet s'ajoutent dans sa configuration.

- ➕ **Trois fichiers du harnais identiques dans les trois kits** : `harness/sast_verdict.py` (une
  seule liste d'extensions analysées, `.py`, `.php` et `.rs` compris), `harness/residus_kit.py`
  (`PORTEE` réunit les dossiers des trois kits : `src`, `bin` et `composer.json` en plus) et
  `harness/run-contract.sh` (les schémas de sécurité contrôlés dans le client sont lus dans le
  contrat, au mot entier, au lieu d'une liste écrite dans le script ; rouge si le contrat n'en
  déclare aucun). Mesuré : sast, sast-autotest, verify, contrat, front-autotest et pytest verts.
  - **Zone** : code du projet. **Conduite** : reprendre les trois fichiers tels quels ; un projet
    dont le contrat déclare un nouveau schéma de sécurité le voit contrôlé sans toucher au script.

- 🔒 **Seconde barrière du cloisonnement en base : politique de ligne PostgreSQL forcée** (ADR-004,
  SEC-K39). Migration `0004_row_level_security` : `todos` sous `ENABLE` + `FORCE ROW LEVEL
  SECURITY`, politique unique `owner_id = todo_proprietaire()` en lecture et en écriture,
  `TRUNCATE` refusé par déclencheur. Les dépôts CQRS et ORM déclarent le propriétaire de chaque
  transaction (`set_config('todo.owner_id', …, true)`) ; leur `save` n'utilise plus
  `ON CONFLICT DO UPDATE` (sous la politique, la ligne d'autrui en conflit lèverait une erreur) :
  mise à jour de la ligne du propriétaire, sinon insertion `ON CONFLICT DO NOTHING`.
  `app.accounts adopt` lève `FORCE` dans sa seule transaction. Règle R1 de `verify`
  (`harness/politique_de_ligne.py`, sans base, mutants déclarés) ; le gate `integration` compare le
  schéma migré au catalogue et éprouve la barrière par des requêtes sans filtre.
  - **Zone** : code du projet (migration, `app/adapter/todo/`, `app/accounts.py`, `harness/verify.py`,
    `harness/politique_de_ligne.py`, `harness/integration.py`, tests).
  - **Conduite** : reprendre la migration et le modèle pour **chaque** table à propriétaire du projet
    (sa colonne, sa variable, ses fonctions renommées au domaine ; `COLONNE`, `POLITIQUE`,
    `FONCTION`, `EXCEPTIONS` de `politique_de_ligne.py`) ; chaque dépôt qui lit ou écrit ces tables
    déclare le propriétaire au début de sa transaction, sinon il ne voit plus rien. Le login de
    l'application doit être propriétaire des tables, sans `BYPASSRLS` ni superutilisateur. Tout
    outil d'exploitation qui touche ces tables sans propriétaire lève `FORCE` dans sa transaction,
    comme `adopt`, ou passe par le port. Jouer `verify`, `integration`, `e2e` (deux persistances),
    `deploiement`. Kit-actix : même mécanisme ; kit-php (MariaDB) : voir l'ADR-004, transposition.

- ➕ **Gate `sast` : une règle illisible est prouvée rouge** (relevé par le nivellement de kit-php).
  Opengrep peut écarter une règle dont le motif ne s'analyse pas en le disant seulement au SARIF
  (`invocations[].toolExecutionNotifications`) ; le verdict (`harness/sast_verdict.py`) lisait déjà
  ces notifications, il est maintenant éprouvé : un test unitaire (code de sortie 0, notification
  d'erreur seule) et deux témoins de `sast-autotest.sh` (fichier de règles à la syntaxe YAML cassée :
  pas de rapport ; motif illisible : « Rule parse error » signalé).
  - **Zone** : code du projet (`harness/sast-autotest.sh`, `tests/harness/test_sast_verdict.py`).
  - **Conduite** : reprendre les deux fichiers, jouer `bash harness/sast-autotest.sh`.

- ⚠️ **Second facteur TOTP, connexion en deux temps, verrouillage croissant** (foyer#47, ADR-003,
  SEC-K36 à SEC-K38, SEC-K06 réécrite). Le mot de passe juste n'ouvre plus qu'une session
  partielle de dix minutes (cookie `__Host-todo_preauth`, réponse de `/api/auth/login` augmentée de
  `step` : `complete`, `mfa` ou `enrolement`) ; elle ne sert qu'aux trois nouvelles opérations
  `/api/auth/second-factor/verify`, `/enrolment` et `/enrolment/confirm` (schéma `preauthCookie`,
  cantonné par la règle C1). Secret TOTP chiffré AES-256-GCM sous `TODO_MFA_KEY` (dépendance
  `cryptography`), pas TOTP à usage unique, dix codes de récupération sous empreinte. Le
  verrouillage par courriel devient croissant (5 échecs : 1 min, doublée, plafond 1 h, mémoire
  24 h, `Retry-After`), partagé entre mot de passe et code. Migration `0003_second_factor`,
  commande `app.accounts reset-second-factor`, écrans de l'îlot (code, enrôlement, codes de
  récupération).
  - **Zone** : code du projet (domaine et application d'identité, adaptateurs, migration, `app/http/`,
    `app/config.py`, contrat, client généré, îlot, harnais `connexion.py`, `e2e-smoke.sh`,
    `run-visual.sh`, `visual.mjs`, `demo/record-todo.mjs`, `repeter-deploiement.sh`,
    `cible-jetable.sh`, `serve.sh`, `integration.py`, `verify.py`, `deployer.sh`) ; socle :
    `harness/mutants.py` (accepte `protege = "SEC-Kxx"`).
  - **Conduite** : reprendre les fichiers, puis `bash docker/verrouiller.sh` et `bash docker/build.sh`.
    **Avant de déployer** : `TODO_MFA_KEY` est exigée (64 caractères hexadécimaux, `openssl rand
    -hex 32`), sinon l'application refuse de démarrer ; `deployer.sh` l'ajoute d'elle-même à un
    `.env` existant qui ne l'a pas. Avec le réglage par défaut `exige`, **chaque compte enrôle son
    facteur à sa connexion suivante** : prévenir les utilisateurs, ou déployer d'abord sous
    `TODO_SECOND_FACTEUR=facultatif` le temps de la transition. Pour l'exiger d'un rôle seulement :
    `facultatif` et le crochet `second_factor_required_for(account)` de `app/http/common.py`. Un
    client qui lisait la réponse de `/api/auth/login` doit regarder `step`. Le smoke contre une
    adresse en service enrôle ses comptes au premier passage (`E2E_ETAT_2FA`, ou `E2E_TOTP_A` /
    `E2E_TOTP_B` pour des comptes déjà enrôlés). Rejouer tous les gates, `VISUAL_MODE=capture`
    pour les écrans nouveaux. Reste ouvert dans foyer#47 : liens à usage unique (invitation,
    réinitialisation), envoi de courriel, inscription à réponse identique.

- ⚠️ **Le jeton porteur naît d'une session récente, jamais du seul mot de passe** (foyer#46,
  SEC-K35). `POST /api/auth/token` n'accepte plus de corps d'identifiants : il exige la session du
  navigateur (`sessionCookie`, en-tête `Origin` compris) ouverte il y a moins de cinq minutes, et
  refuse un jeton porteur (401 « Reconnexion requise. »). `LogIn` n'ouvre plus que des sessions ;
  le nouveau cas d'usage `IssueBearerToken` délivre le jeton. La règle C1 de `verify` rougit si le
  contrat redonne un corps d'identifiants ou un autre schéma à `issueToken`. Le harnais se connecte
  par `harness/connexion.py` (session, puis jeton).
  - **Zone** : code du projet (`app/application/identity/`, `app/http/`, contrat, client généré,
    `harness/verify.py`, `harness/connexion.py`, harnais qui obtenaient un jeton).
  - **Conduite** : reprendre les fichiers ; tout client d'API qui postait courriel et mot de passe
    à `/api/auth/token` se connecte d'abord (`/api/auth/login`), puis demande le jeton avec le
    cookie reçu dans les cinq minutes. Rejouer `verify`, `unit`, `e2e`, `fuzz`, `dast`, `visuel`
    et `deploiement`.

- ⚠️ **Règle P1 du gate `verify` : plus de variable `TODO_*` dans un projet dérivé**
  (`harness/residus_kit.py`). Un projet dérivé renomme les variables d'environnement du kit
  d'exemple à son préfixe ; P1 rougit sur la première qui reste dans ce qu'il exécute ou livre
  (code, harnais, tests, déploiement, images, atelier, front), hors documentation et hors socle.
  **Activation** : la règle ne vaut que si la racine porte un registre Foyer (`PROJET.md`,
  `RETROFIT.md` ou `RELEASE.md`) dont l'origine est écrite (`kit-origine: kit-<nom> @ <commit>` de
  l'en-tête machine, ou la ligne « Kit d'origine ») ; le kit n'a pas de registre, elle y est
  inopérante. Elle s'arme d'elle-même à la phase B, geste 1, qui écrit l'origine.
  - **Zone** : code du projet (`verify.py`, `residus_kit.py`, `tests/harness/test_residus_kit.py`).
  - **Conduite** : reprendre les trois fichiers et jouer `verify`. Si P1 rougit : renommer les
    variables au préfixe du projet partout où elles sont lues et posées (application, lanceurs,
    harnais, `.env` d'exemple, déploiement), puis rejouer tous les gates. Un projet qui garde
    délibérément le préfixe du kit le décide par ADR et ne reprend pas P1.

- ⚠️ **C1 opération par opération, contrat en avance sur le code ; fuzz et DAST sur les opérations
  servies** (`harness/verify.py`, `harness/contrat_servi.py`, `harness/cible-jetable.sh`,
  `run-fuzz.sh`, `run-dast.sh`, `run-verify.sh`). Le contrat s'écrit en conception (#91) et peut
  décrire des opérations que le code ne sert pas encore. C1 compare désormais, pour chaque
  opération **servie**, sa forme à celle du contrat (paramètres, corps, codes, sécurité effective,
  schémas cités et leur fermeture) ; une opération servie absente du contrat rougit. Les opérations
  du contrat pas encore servies sont listées dans `harness/rapports/contrat/a-servir.txt` (le seul
  dossier monté en écriture par `run-verify.sh`) et ne bloquent qu'avec `CONTRAT_COMPLET=1`. La
  cible jetable écrit le contrat réduit aux opérations servies (`contrat-servi.json`), que le fuzz
  et le DAST importent : une opération non servie ne prouverait qu'un 404. `verify.py` est
  découpé en fonctions importables (tests : `tests/harness/test_verify_c1.py`,
  `test_contrat_servi.py`).
  - **Zone** : code du projet.
  - **Conduite** : reprendre les six fichiers et les deux tests ; garder les règles de sécurité du
    contrat propres au projet (`c1_regles_du_contrat`). Un projet dont le contrat est entièrement
    servi ne voit pas de différence ; sinon C1, jusqu'ici rouge sur chaque opération à venir,
    devient vert et la liste `a-servir.txt` les porte. Mettre `CONTRAT_COMPLET=1` dans la CI de
    promotion : c'est là que la liste doit être vide. Schémas du contrat que plus aucune opération
    servie ne cite : C1 ne les compare plus.

- ➕ **Gate `contrat` durci, et éprouvé** (`harness/run-contract.sh`, `harness/front-autotest.sh`).
  Le gate monte l'arbre en lecture seule, rougit si le client n'est pas générable (il disait
  « désynchronisé »), s'il ne porte pas toutes les opérations du contrat ou ses schémas de sécurité,
  et montre le début de l'écart. `front-autotest.sh` prouve sur une copie qu'un octet changé dans
  `api.ts`, ou une opération ajoutée au contrat sans régénérer le client, le rend rouge pour cette
  raison (dans `ci.sh`, quelques secondes).
  - **Zone** : code du projet.
  - **Conduite** : reprendre les deux scripts ; régler les noms des schémas de sécurité
    (`bearerAuth`, `sessionCookie`) et le chemin du front sur ceux du projet ; jouer
    `front-autotest.sh`.

- 🔒 **DAST : échec fermé sur un journal de la cible illisible** (`harness/dast_verdict.py`). Le
  gate comptait les 5xx de la cible dans son journal par un motif du format texte d'uvicorn : un
  journal passé en JSON (guillemets échappés) ne montrait plus aucune réponse, et une 5xx ne
  rougissait plus le gate. Le verdict lit le format texte et le JSON (la ligne d'accès dans
  `message`), et rougit quand aucune réponse n'est lisible.
  - **Pourquoi** : constaté dans un projet dérivé dont le journal était passé en JSON : le DAST y
    était vert sans mesure.
  - **Zone** : code du projet (`run-dast.sh`, nouveau `dast_verdict.py`, test
    `tests/harness/test_dast_verdict.py`).
  - **Conduite** : reprendre les trois fichiers ; jouer `run-dast.sh`. Un projet dont le journal a
    un autre format adapte `codes()` et garde l'échec fermé.

- ⚠️ **SAST : échec fermé, front analysé, témoins des règles** (nivellement des kits, mécanisme
  mûri dans un projet dérivé). `harness/sast_verdict.py` remplace le jugement en ligne de
  `run-sast.sh` : rouge sur une règle déclarée dans `harness/sast/*.yml` mais non chargée (schéma
  cassé), une règle chargée non déclarée, une erreur ou un code non nul d'Opengrep, un fichier du
  produit non analysé (exclusions par défaut `tests/`, `build/`, `vendor/`, fichier minifié, plus de
  1 Mo), une extension inconnue, un `.semgrepignore` dans le produit, un tri mal formé, périmé ou sans
  raison dans `TRIAGE.md`, une ligne au tri pour une règle `sans_exception: true`. `nosemgrep` est
  désactivé. Le produit analysé est `app/` **et** `frontend-todos/src` (`PRODUIT` dans
  `run-sast.sh`), avec cinq règles du front (`harness/sast/front.yml` : HTML brut, cadre sans bac à
  sable, appel réseau hors du transport, lien nouvel onglet sans `rel`). Chaque règle a ses témoins
  (`harness/sast/temoins/<règle>/`, lignes `SAST-ROUGE`) ; `harness/sast-autotest.sh` les rejoue avec
  Opengrep, puis prouve sur une copie que chaque contournement rougit pour sa raison (dans `ci.sh`,
  environ une minute). Tests du verdict : `tests/harness/`, joués par le gate `unit`.
  - **Pourquoi** : le gate ne disait vert que sur ce qu'Opengrep voulait bien lire ; une règle
    cassée, un fichier sauté ou un `nosemgrep` passaient en silence.
  - **Zone** : code du projet (aucun fichier du socle).
  - **Conduite** : reprendre `sast_verdict.py`, `run-sast.sh`, `sast-autotest.sh`, `front.yml`,
    `temoins/` et `tests/harness/test_sast_verdict.py` ; régler `PRODUIT` et les `paths` de
    `front.yml` sur le front du projet ; ajouter un dossier de témoins pour chaque règle propre au
    projet (sinon « règle sans témoin ») ; jouer `run-sast.sh` : chaque ligne d'`acceptes.txt`
    doit avoir sa raison dans `TRIAGE.md` et ne pas accepter plus qu'il n'en reste.

## 2026-12-02

- ⚠️ **Le contrat s'écrit en conception, le code le tient** (#91 ; `skills/contrat-api.md`,
  élément 0). `openapi/todos.openapi.json` n'est plus régénéré depuis FastAPI : la règle C1 de
  `harness/verify.py` compare la **forme** du contrat (chemins, verbes, paramètres, corps, codes,
  schémas, sécurité) à celle du spec généré, sans les textes ni les exemples, et nomme les écarts.
  `harness/dump_openapi.py` écrit un relevé dans `harness/rapports/contrat/` (option `--vers`).
  Le contrat porte un exemple par schéma de réponse (la maquette les sert). `gen-api.mjs` génère
  tous les verbes (`PUT` compris), tous les paramètres de chemin et les paramètres de requête,
  lit `OPENAPI_CONTRAT`, et **échoue** sur une opération qu'il ne sait pas générer (il l'omettait).
  - **Zone** : code du projet (aucun fichier du socle).
  - **Conduite** : un projet qui régénérait son contrat par `dump_openapi.py` arrête de le faire.
    Son fichier actuel devient le contrat de référence ; reprendre `verify.py` (C1),
    `dump_openapi.py` et `gen-api.mjs`, jouer `verify` : C1 doit rester vert. Un projet dont le
    contrat n'a jamais été écrit en conception le relit contre le PRD avant de le figer.
    Régénérer `api.ts` (`npm run gen:api`) : il peut gagner des opérations jusqu'ici omises.
- ⚠️ **SAST, fuzz, DAST actif et mutation au plancher** (décision du PO ; `skills/gates.md`, second
  motif d'entrée : revue humaine faible). Les quatre scripts rendent un code de sortie non nul sur :
  un constat absent de `harness/sast/acceptes.txt` ; une erreur 500 du fuzz ou un adaptateur sans
  passage ; une règle de ZAP absente de `harness/dast/acceptes.txt` ou une réponse 5xx ; un score de
  mutation sous `harness/mutation/seuil.txt` (83 %). Chacun rougit aussi quand il ne produit pas son
  rapport. Les quatre entrent dans `ci.sh` ; le DAST passe en actif par défaut, contre la cible
  jetable seulement, sur les deux adaptateurs. Durée ajoutée à `ci.sh` : environ 10 minutes.
  - **Pourquoi** : le kit sert à des projets dont le code est généré et peu relu ; personne ne
    triait les rapports de jalon. Essai : une injection SQL posée exprès est vue par le SAST, par le
    fuzz (une erreur 500) et par le DAST actif (règle 40018), pas par le DAST passif.
  - **Zone** : code du projet (scripts du harnais, `ci.sh`, trois fichiers de tri).
  - **Conduite** : reprendre les quatre scripts et les trois fichiers de tri ; jouer chaque gate ;
    pour chaque rouge, corriger ou accepter avec sa raison (ligne dans le fichier de tri, raison
    dans le `TRIAGE.md` voisin) ; mesurer le score de mutation du projet et l'écrire comme seuil.
    Un projet dont la revue humaine est réelle peut garder ces contrôles au jalon : c'est une
    décision tracée en ADR.

- ➕ **Cloisonnement énuméré depuis le contrat** : `tests/http/test_cloisonnement_contrat.py`
  (lettre de mission sécurité, story 7).
  - **Zone** : code du projet (un fichier de test, dans le gate `unit`, +1 s).
  - **Pourquoi** : le cloisonnement était prouvé route par route, par des tests écrits à la main ;
    une route ajoutée sans son test passait. Le test lit les opérations dans le contrat, sur les
    deux adaptateurs, et échoue tant qu'il ne sait pas éprouver une opération : route servie hors
    contrat, opération ouverte non déclarée, opération à identifiant sans fabricant.
  - **Mesuré** : une route factice sans contrôle de propriétaire, ajoutée au contrat et aux deux
    adaptateurs, fait rougir le test (« B obtient 200 sur l'objet de A ») ; sans fabricant déclaré,
    il rougit aussi. Une route servie hors contrat rougit, sur FastAPI comme sur Starlette.
  - **Limite** : le test joue sur les doubles en mémoire. Un filtre de propriétaire retiré d'un
    adaptateur de persistance réel le laisse vert ; c'est le gate `integration` qui rougit, et lui
    est écrit opération par opération. Une route nouvelle y ajoute donc sa ligne.
  - **À faire** : reprendre le fichier ; déclarer `PUBLIQUES`, `FABRICANTS` et `CORPS` du projet.

- ➕ **Modèle de menaces du kit : `docs/modele-de-menaces.md`**, tests de sécurité reliés à ses
  exigences (lettre de mission sécurité, story 6).
  - **Zone** : code du projet (`docs/modele-de-menaces.md`, `docs/sec-hors-test.md`,
    `harness/run-trace-sec.sh`, un identifiant en commentaire de 39 tests).
  - **Pourquoi** : le kit avait 38 tests `@security` et aucune exigence écrite. 27 exigences
    `SEC-Kxx`, tirées des ADR ; le gate `trace-sec` lit ce modèle et celui du projet, et n'est
    plus « non joué » sur le kit nu.
  - **Mesuré** : 26 exigences citées par un test, 1 tenue par l'analyse statique (motif écrit),
    0 sans preuve ; 1 test `@security` ne prouvait aucune exigence écrite (ajoutée : SEC-K22).
  - **À faire** : à l'amorçage, retirer la section « Démonstration » avec le domaine Todo et
    reprendre le cloisonnement dans le modèle du projet, sous ses identifiants.

- ➕ **`trace-sec` reconnaît la série `SEC-Kxx`**, réservée aux exigences d'un kit.
  - **Zone** : socle (`harness/trace_sec.py`, `socle.sha256`).
  - **Pourquoi** : un kit qui porte son modèle de menaces ne doit pas croiser la numérotation
    `SEC-xxx` du projet. Les identifiants à trois chiffres sont lus comme avant.
  - **À faire** : reprendre le socle.

- ➕ **DAST : `harness/run-dast.sh`**, et cible jetable commune au fuzz (lettre de mission
  sécurité, story 5).
  - **Zone** : code du projet (`harness/run-dast.sh`, `harness/cible-jetable.sh`,
    `harness/dast/TRIAGE.md` ; `run-fuzz.sh` utilise la cible commune). Hors `ci.sh`.
  - **Pourquoi** : le DAST était une exigence de jalon sans outil dans le harnais. ZAP 2.17.1
    (image épinglée par empreinte), `-silent`, importe le contrat et appelle chaque opération avec
    un jeton porteur ; passif par défaut, `DAST_MODE=actif` contre la cible jetable seulement ;
    SARIF ; rien ne bloque.
  - **Mesuré** : passif 24 s, 2 constats informatifs ; actif 214 s, 6 constats triés, aucune erreur
    500 sur environ 2 800 requêtes. Un en-tête de sécurité retiré exprès est vu (règle 10021).
  - **À faire** : reprendre les trois fichiers ; ne jamais viser un hébergement en mode actif.

- ➕ **Fuzz du contrat : `harness/run-fuzz.sh`** (lettre de mission sécurité, story 4).
  - **Zone** : code du projet (`harness/run-fuzz.sh`). Hors `ci.sh` : une à trois minutes.
  - **Pourquoi** : « aucune erreur 500 déclenchable par l'appelant » n'était tenu que par des
    exemples. Schemathesis v4.34.4 (image épinglée par empreinte) génère les requêtes depuis
    `openapi/todos.openapi.json`, sur les deux adaptateurs HTTP ; réseau Docker interne, base
    jetable, graine fixe ; JUnit ; rapport de jalon, rien ne bloque.
  - **Mesuré** : 858 cas par adaptateur, aucune erreur 500, 75 s. La validation du libellé retirée
    exprès : une erreur 500 rapportée sur `POST /api/todos`.
  - **À faire** : reprendre le script, changer le nom du contrat s'il a été renommé.

- ➕ **Test de mutation : `harness/run-mutation.sh`** (lettre de mission sécurité, story 3).
  - **Zone** : code du projet (`harness/run-mutation.sh`, `harness/mutation/TRIAGE.md`, quinze
    tests, `requirements-dev.txt` et verrous). Hors `ci.sh` : plusieurs minutes.
  - **Pourquoi** : la couverture dit qu'une ligne est jouée, pas qu'un test rougit si elle casse.
    mutmut sur le domaine et les cas d'usage, sans réseau ; rapport de jalon, rien ne bloque.
  - **Mesuré** : 74,5 % au premier passage, 83,8 % après quinze tests ; 59 survivants acceptés avec
    leur raison (47 sont des textes de messages).
  - **À faire** : reprendre le script, le jouer avant une gate review, trier les survivants.

- ➕ **Tests de propriétés (Hypothesis)** sur le domaine, l'identité et le cloisonnement (lettre de
  mission sécurité, story 2).
  - **Zone** : code du projet (`tests/conftest.py`, `tests/unit/*_proprietes.py`,
    `tests/application/test_cloisonnement_proprietes.py`, `requirements-dev.txt` et verrous).
  - **Pourquoi** : les invariants étaient testés sur quelques exemples. Treize propriétés, profil
    déterministe (mêmes exemples en local et en CI, 100 par propriété), +3,5 s sur le gate `unit`.
  - **Mesuré** : quatre règles cassées exprès font rougir ces tests ; les tests existants les
    voyaient déjà toutes les quatre. Le gain est la généralité, pas une détection nouvelle.
  - **À faire** : reprendre le profil et écrire les propriétés du domaine du projet ;
    `bash docker/verrouiller.sh` après l'ajout de `hypothesis`.

- ➕ **SAST dans le harnais : `harness/run-sast.sh`** (lettre de mission sécurité, story 1).
  - **Zone** : code du projet (`harness/run-sast.sh`, `harness/sast/`, une ligne de `ci.sh`).
  - **Pourquoi** : l'analyse statique était dans les modèles de CI, pas dans le harnais. Opengrep
    sans réseau, règles locales, SARIF ; rapport de jalon, rien ne bloque.
  - **À faire** : reprendre le script et les règles ; ajouter les règles du projet à côté ; trier le
    premier passage dans `harness/sast/TRIAGE.md`.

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

## Sur `dev`, pas encore sur `main`

- ➕ **Catalogue de mutants : clés facultatives `cwe` et `capec`** (2026-12-05). Un mutant peut citer
  les faiblesses CWE et les schémas CAPEC qu'il couvre ; le gate `mutants` les ignore.
  `python3 -I tools/cwe/veille.py statut <projet> --kit fastapi`, lancé depuis le dépôt Foyer, en tire la couverture
  par exigence et les faiblesses applicables orphelines. Décision : `skills/ADR-veille-cwe.md`.
  - **Zone** : code du projet (le catalogue) ; aucun fichier du socle ne change.
  - **À faire** : rien d'obligatoire. Pour suivre la couverture, l'AppSec ajoute `cwe = [...]` aux
    mutants `SEC-xxx` existants.
- ➕ **Gate `mutants` : mutants déclarés, tirés des exigences** (2026-12-04). Un catalogue
  `tests/mutants/catalogue.toml`, écrit par les gardiens : chaque mutant casse une règle nommée
  (`SEC-xxx`, `R-…`), 5 au plus par exigence, et désigne ses fichiers de test. `bash harness/run-mutants.sh`
  l'applique sur une copie et rejoue ces tests ; rouge si un mutant survit sans être déclaré, si un
  survivant déclaré (`attendu = "survivant"`, avec sa story) est tué, si un mutant est orphelin ou une
  sélection invalide. Le gate est testé par `bash harness/mutants-autotest.sh` (sept cas). Les deux sont
  ajoutés à `ci.sh`. Décision : `skills/ADR-mutants-declares.md`.
  - **Zone** : socle pour `harness/mutants.py` et `harness/mutants-autotest.sh` ; code du projet pour
    `harness/run-mutants.sh` (l'image), le catalogue, `ci.sh` et la ligne de `AGENTS.md`.
  - **À faire** : reprendre les deux fichiers du socle et `run-mutants.sh` ; créer un catalogue vide ;
    ajouter les deux lignes à `ci.sh` et la ligne de la table des gates ; puis les gardiens peuplent le
    catalogue à partir des exigences SEC. Sélectionner des **fichiers** de test, pas des dossiers :
    sur un projet de 60 stories, la suite unitaire entière coûte deux minutes par mutant.

## 2026-11-30 (dans `main` par #72 et #84)

- ➕ **Lint en rapport de jalon** (#56) : `bash harness/run-lint.sh`, ajouté à `ci.sh`, jamais
  bloquant ; ruff (image officielle épinglée, SARIF) ; rapport dans `harness/rapports/lint/`, à trier en gate review
  (79 constat(s) au premier passage, le 2026-11-30).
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

- 🔒 **`deployer.sh` refuse un `ALWAYSDATA_SITE` qui ne désigne aucun site** (#41).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `faux-hebergeur.py`). La répétition locale
    (`harness/repeter-deploiement.sh`) gagne aussi son scénario : code du projet.
  - **Pourquoi** : un numéro de site inexistant faisait échouer le redémarrage une fois la base et
    l'utilisateur créés, et laissait l'hébergeur à moitié configuré.
  - **À faire** : remplacer les fichiers du socle. Aucune migration.
- **Agents et MCP** (#65) : **en pause**, sa forme va changer. Ne pas reporter.
- ➕ **Atelier de retouche UX** (#75), même contrat que celui de kit-actix.
  - **Zone** : code du projet : `atelier/`, `harness/structure.sh`, `harness/perimetre.sh`,
    `harness/hooks/`, `harness/e2e-atelier.sh`, `.claude/`, `CLAUDE.md`, `frontend-todos/index.html`
    et `vite.atelier.config.mjs`, `docs/demandes-domaine/MODELE.md`.
  - **Pourquoi** : retoucher l'îlot avec un agent, l'application rechargée à chaud, sans que
    l'architecture ni le domaine ne bougent : voyant, fin de tour et commit refusés en rouge ou hors
    du périmètre.
  - **À faire** : facultatif ; copier ces fichiers, puis `bash harness/e2e-atelier.sh`.
- ➕ **Gate `architecture`** (#75) : sens des dépendances entre couches et un test par cas d'usage,
  en Python standard (`harness/architecture.py`, `harness/run-architecture.sh`), ajouté à `ci.sh`.
  - **Zone** : code du projet.
  - **À faire** : avant de l'ajouter à sa CI, le jouer, et lister ses propres écarts hérités dans
    `harness/architecture-ecarts.txt` avec leur motif ; sinon la CI passe au rouge. import-linter,
    nommé par l'issue, n'est retenu par aucune décision d'outillage de la méthode : le gate s'en
    passe, sans dépendance nouvelle.

## 2026-11-18

- ➕ **Création de la base et du site par l'API de l'hébergeur, retour arrière par `revenir.sh`**
  (d21a88c, #44).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `revenir.sh`, `faux-hebergeur.py`) et code du
    projet (`deployer.sh`).
  - **À faire** : remplacer le socle, puis reporter dans `deployer.sh` l'appel aux gestes communs.
- 🔒 **Le corps refusé est lu avant la réponse 413** (7e32927).
  - **Zone** : code du projet (adaptateur HTTP).
  - **Pourquoi** : derrière le frontal de l'hébergeur, un refus envoyé sans lire le corps se perdait
    une fois sur huit. La limite de taille ne protégeait donc plus de façon fiable.
  - **À faire** : reporter dans tout projet déployé derrière un frontal. Le corps est lu jusqu'à
    1 Mio et 5 s au plus.
  - Le même commit ajoute le smoke public (`E2E_PROFIL=public`) : amélioration facultative.
- ⚠️ **Authentification, cloisonnement par propriétaire, déploiement infogéré** (ac67318, ADR-001).
  - **Zone** : code du projet.
  - **Ce qui casse** :
    - le contrat passe en 2.0.0 ;
    - chaque tâche porte un propriétaire ;
    - toute l'API demande une session ou un jeton porteur ;
    - les migrations sont tracées (`python -m app.migrate`) ;
    - FastAPI passe de 0.115.5 à 0.163.2, à cause d'alertes sur Starlette ;
    - les gates se connectent avec un login sans privilège.
  - **Conduite** :
    - avant : sauvegarde de la base, et décision du projet sur le propriétaire des données
      existantes ;
    - pendant : régénérer le client du front depuis le nouveau contrat, et jouer les migrations par
      l'outil ;
    - après : rejouer tous les gates ;
    - retour arrière : la version précédente et la sauvegarde.
  - La montée de FastAPI est un correctif de sécurité en soi. Un projet qui ne reprend pas
    l'authentification la reporte quand même.
