# Journal des évolutions — kit-php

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

## 2026-12-20 (nivellement des kits : sécurité outillée)

- ➕ **Identité déléguée servie aussi par l'adaptateur vanilla (ADR-005 du kit amendé ; SEC-K51),
  comme kit-fastapi et kit-actix sur leurs deux adaptateurs** (2026-12-22) : `TODO_HTTP=vanilla`
  avec `TODO_IDENTITE=oidc` ne refuse plus de démarrer ; même contrat qu'apiplatform (navigations,
  santé `delegue`, 403 sur la connexion par mot de passe, l'inscription et le second facteur,
  fournisseur injoignable, demande à usage unique, déconnexion avec `endSessionUrl`, jeton porteur
  depuis une session de moins de cinq minutes). Session par cookie `kit_session` (HttpOnly,
  SameSite=Strict, Secure en https) gardée en base en empreinte HMAC (`web_sessions`,
  `OuvrirSession`, `ResoudreSession`, `FermerSession`) : `session_idle`, `session_max`, révocation
  SEC-K48, compte effacé ; origine contrôlée sur les requêtes non sûres (`TodoApp\Http\Origine`,
  partagée avec `OriginGuard`). Le gate `oidc` joue la même liste d'assertions sur les deux
  adaptateurs ; `verify` (C1) juge aussi `Application::OPERATIONS_DELEGUEES` ; mutants
  `M-SEC-K51-1..5`. Identité interne : vanilla sert en plus `GET /api/auth/config` (`interne`,
  sans inscription), comme apiplatform ; rien d'autre ne change. Facultatif ; pour le reprendre : jouer
  `php bin/migrate.php up` (`0010_sessions_deleguees`, réversible) et, en vanilla, livrer `vendor/`
  (`composer install`) : sans lui, l'API répond 503 en mode `oidc`.

- ➕ **Gate `k8s` : l'architecture Sluis par zone (ADR-006 du kit, proposé), comme kit-actix et
  kit-fastapi** (2026-12-22) : `deploiement/k8s/` (k3d, zones production et confiance en refus
  réseau par défaut, Pod Security « restricted », plafonds, OpenBao raft par Helm, MySQL en
  StatefulSet dans chaque zone, image FrankenPHP non-root sans shell ni apk, scannée par Trivy sans
  exception, `image/Caddyfile` pendant de `public/.htaccess`) et `harness/e2e-k8s.sh` : `e2e-apiplatform` entier contre le cluster en HTTPS, seconde
  barrière vérifiée sur la base du cluster, réseau fermé, effacement, perte totale reconstruite
  depuis les sauvegardes et une clé age. Dans `ci.sh`, sauté par `KIT_K8S=0` (écrit « non joué »).
  `bin/migrate.php up --coffre` migre le coffre de clés ; `harness/connexion.py` accepte une
  autorité de test (`CONNEXION_CA`) et résout `*.localhost` sur la boucle locale. Écart : une
  seule réplique (sessions d'API Platform en fichiers du pod). Facultatif : à reprendre si le
  projet vise Sluis.

- ⚠️ **Identité déléguée OpenID Connect (ADR-005 du kit, proposé ; SEC-K50), comme kit-actix et
  kit-fastapi** (2026-12-22) : `TODO_IDENTITE=oidc` (apiplatform), `OIDC_ISSUER`, `OIDC_CLIENT_ID`,
  `OIDC_CLIENT_SECRET`, `OIDC_REDIRECT_URI` (`OIDC_ISSUER_INTERNE` facultatif). Code
  d'autorisation, PKCE S256, `state` et `nonce`, demande en base (`oidc_requests`, état en
  empreinte, usage unique), jeton d'identité vérifié par `firebase/php-jwt` v7 (BSD-3-Clause),
  algorithmes asymétriques seulement, compte désigné par (émetteur, sujet) et jamais rattaché par
  le courriel. Routes par mot de passe et du second facteur en 403, santé `secondFactor: delegue`,
  fournisseur injoignable : `/#connexion-indisponible`, 503 au départ. Contrat : `authConfig`,
  `oidcStart`, `oidcCallback` (navigations, 303), `LogoutView` ; le générateur du client range les
  opérations de navigation dans `navigations` ; l'îlot a l'écran de connexion déléguée. vanilla :
  refus au démarrage (écart levé le même jour, entrée SEC-K51 ci-dessus). Gate `oidc` (`harness/e2e-oidc.sh`, Keycloak dev)
  dans `ci.sh`, mutants `M-SEC-K50-1..5`.
  - **Changement cassant, conduite** : (1) jouer `php bin/migrate.php up` (`0009_identite_deleguee` :
    colonnes `external_issuer`, `external_subject`, `password_hash` nullable, contrainte `CHECK`,
    table `oidc_requests`) ; MariaDB 10.2 au moins pour la contrainte ; la descente est refusée tant
    qu'un compte délégué existe ; (2) `composer install` (nouvelle dépendance `firebase/php-jwt`) ;
    (3) régénérer le client (`npm run build` dans `frontend-todos/`) : `gen-api.mjs` produit
    `navigations` et rend `| null` pour un champ `nullable` ; (4) en identité déléguée, la
    déconnexion rend 200 et `{endSessionUrl}` (204 en interne, inchangé) : un client qui attendait
    204 suit le champ ; (5) identité interne : rien d'autre à faire.

- ⚠️ **Courriel chiffré et index aveugle (ADR-002 du kit, point 11 ; SEC-K49), comme kit-fastapi**
  (2026-12-22) : aux nouveaux standards (`TODO_PROTECTION=par-personne`), le courriel est chiffré
  sous la clé de la personne (`pp1:`) et retrouvé par un index aveugle (`email_index`, HMAC du
  service de clés, clé `<OPENBAO_CLE>-index`, port `Chiffreur::indexer`). Un compte dont la clé est
  détruite (effacé, puis restauré d'une sauvegarde) est introuvable, et son jeton porteur n'ouvre
  plus rien, sur apiplatform comme sur vanilla (`Application::authenticate` exige un compte
  lisible). `protect-existing` protège aussi les courriels clairs hérités, `renew-keys` les
  rechiffre. Preuves : `effacement` (protect-existing et renew-keys contre OpenBao serveur),
  `chiffrement`, `integration`, mutants `M-SEC-K49-1..3`.
  - **Changement cassant, conduite** : (1) jouer `php bin/migrate.php up` (`0008_courriel_protege`) ;
    aux anciens standards, `email_index` reçoit le courriel normalisé, rien d'autre ne change ;
    (2) aux nouveaux standards : `harness/secrets/cle-maitresse.sh ajouter-index` (la clé d'index
    rejoint le fichier SOPS du dépôt ; elle ne tourne jamais, une autre clé perdrait les comptes),
    `coffre-serveur.sh importer` (importée en type `hmac`, politique de l'AppRole mise à jour), puis
    `php bin/account.php protect-existing` pour chiffrer les courriels hérités ; (3) toute
    requête du projet qui cherche un compte par `email` passe par `AccountRepository::findByEmail`.

- 🔒 **`reset-second-factor` révoque les sessions et les jetons (SEC-K48), comme kit-fastapi**
  (2026-12-22) : un second facteur remis à zéro pour un facteur perdu (ou volé) laissait ouvertes
  les sessions et valides les jetons porteurs du compte. `bin/account.php reset-second-factor`
  passe maintenant par `RevoquerAcces` : jetons supprimés, sessions antérieures refusées
  (`accounts.sessions_revoquees_a`, migration `0007_revocation_sessions`, lue par
  `AccountUserProvider`). Preuves : `integration`, `e2e-apiplatform`, mutants `M-SEC-K48-1..2`.
  Conduite : jouer `php bin/migrate.php up`, reprendre `bin/account.php`,
  `src/Application/Account/RevoquerAcces.php` et le contrôle du fournisseur d'utilisateurs.

- ⚠️ **Mots de passe en Argon2id, migration douce (ADR-001 du kit amendé ; foyer#48), comme
  kit-actix et kit-fastapi** (2026-12-22) : `NativePasswordHasher` hache en Argon2id (19 456 Kio,
  2 passes, 1 fil), servi à Symfony par `KitPasswordHasher` ; les empreintes bcrypt existantes se
  vérifient encore et sont refaites à la connexion suivante (`PasswordUpgraderInterface`,
  `AccountRepository::changerHachage`, conditionnel). Les codes de récupération du second facteur
  restent sous HMAC, comme dans kit-fastapi et kit-actix (même choix dans les trois kits, ADR-003 :
  dix vérifications lentes par essai seraient un déni de service). Preuves : `integration`, `e2e-apiplatform` (rehachage à la connexion), mutants
  `M-SEC-K01-1..3`.
  - **Changement cassant, conduite** : (1) vérifier que le PHP de l'hébergeur a Argon2id
    (`php -r 'var_dump(defined("PASSWORD_ARGON2ID"));'`) : sans lui, la création de compte est
    refusée (échec fermé, jamais de repli) ; (2) prévoir 19 Mio de mémoire par connexion
    simultanée ; (3) rien à migrer : les empreintes se refont seules ; un outil du projet qui
    hache un mot de passe passe par le port `PasswordHasher`.

- ➕ **Atelier : `--arreter` et `--nettoyer` sans l'environnement du lancement ; gate `atelier` en
  mode complet** (2026-12-22) : `atelier/lancer.sh` donne à compose des valeurs de remplissage
  (jamais des secrets) pour arrêter ou nettoyer un atelier lancé depuis un autre shell ; il
  échouait sur `ATELIER_KIT_SECRET`. `harness/e2e-atelier.sh` démarre la base et le back du profil
  `complet`, comme `lancer.sh` (sans lui, Vite ne trouvait pas `back`). Facultatif : reprendre les
  deux fichiers.

- ➕ **Outillage aligné entre kits** : `harness/sast_verdict.py` identique octet pour octet à celui
  de kit-fastapi (`.rs` parmi les extensions analysées, style f-string ; sans effet sur ce kit) ;
  `harness/run-contract.sh` identique à celui de kit-actix : les opérations de navigation du client
  (`navigations`, redirections 303) comptent parmi les opérations générées (aucune ici : sans
  effet). Facultatif pour un projet dérivé : reprendre les deux fichiers.

- ⚠️ **Seconde barrière du cloisonnement sur MariaDB/MySQL (ADR-004 du kit, proposé ; SEC-K39)** :
  migration `0006_seconde_barriere`, la table des tâches devient privée (`todos_lignes`) ;
  l'application lit et écrit la vue `todos` (`SQL SECURITY DEFINER … WITH CASCADED CHECK OPTION`)
  qui ne rend que le propriétaire posé par SA connexion (`todo_contexte` par `CONNECTION_ID()`,
  posé et retiré par le décorateur `BarriereDeLigne` autour des deux dépôts). Ni variable de
  session (1351), ni fonction stockée, ni déclencheur (1419 sous journal binaire). Deux comptes de
  base facultatifs (`DB_MIGRATIONS_USER`, `DB_MIGRATIONS_PASSWORD`) : `bin/migrate.php` migre par
  le compte des migrations puis n'accorde au login de l'application que les vues et les tables sans
  propriétaire de ligne. Harnais local à deux comptes (`kit_php_mig`, `kit_php_app`) ; répétition :
  `integration` sur MariaDB avec journal binaire, à deux comptes ; site déployé à un compte
  (l'API de l'hébergeur n'en crée qu'un). Preuves : `integration` (catalogue, requêtes sans
  filtre, droits), `verify` règle R1 (`harness/barriere_de_ligne.php`), mutants `M-SEC-K39-1..5`.
  - **Changement cassant, conduite** : (1) jouer `php bin/migrate.php up` (0006) ; (2) toute
    requête écrite hors des dépôts du kit sur `todos` ne voit plus rien sans contexte : la faire
    passer par le port, ou, pour un outil d'exploitation, lire `todos_lignes` par le compte des
    migrations ; (3) une table à `owner_id` ajoutée par le projet suit le même modèle (vue DEFINER,
    CHECK OPTION, `CONNECTION_ID()`), sinon `verify` R1 rougit ; (4) facultatif : créer un second
    utilisateur de base propriétaire du schéma, avec `GRANT OPTION` sur sa base, et poser
    `DB_MIGRATIONS_USER` et `DB_MIGRATIONS_PASSWORD` pour les migrations seulement (jamais dans la
    configuration du serveur web) ; retour arrière : `php bin/migrate.php down` (0006).

- ➕ **Protection par personne, suite (foyer#59, ADR-002 du kit)** : effacement par l'API
  (`DELETE /api/me`, `eraseAccount`, schémas `EffacementInput` et `Erased` de kit-actix ; depuis
  la session seulement, sous contrôle d'origine, phrase « effacer mon compte » ; 403 par jeton
  porteur ; règle C1 qui rougit si l'opération accepte autre chose que la session ; vanilla ne la
  sert pas, motivé dans l'ADR-002) ; `php bin/account.php renew-keys <courriel>|--all` (nouvelle
  clé, données réécrites, PUIS anciennes clés détruites, motif `compromission`) ;
  `php bin/account.php protect-existing` (rétrofit, libellés clairs hérités protégés par lots,
  rejouable). Port `CoffreDeCles` : `desactiver`, `detruireSauf` ; port `AccountRepository` :
  `ids` (parcours par lots). Exigences SEC-K46, SEC-K47, deux mutants déclarés.
  - **Mesuré** : `e2e-apiplatform` 🟢 (jeton → 403, sans origine → 403, phrase fausse ou champ
    inconnu → 400, effacement → 200, puis session, jeton et mot de passe → 401) ; `unit`,
    `mutants`, `verify`, `contrat`, tests du harnais 🟢.
  - **Zone** : code du projet ; aucun fichier du socle. Un projet qui implémente lui-même
    `CoffreDeCles` ou `AccountRepository` ajoute les nouvelles méthodes.
  - **Reste** : courriel chiffré et index aveugle (point 11 de kit-actix) ; `renew-keys` et
    `protect-existing` prouvés par les tests du domaine, pas encore de bout en bout contre OpenBao.

- ⚠️ **Second facteur et jeton depuis la session (foyer#48, foyer#46, ADR-003 du kit)**, repris de
  kit-fastapi, mêmes opérations et mêmes schémas de contrat : connexion en deux temps (`LoginView.step`
  = `complete`, `mfa`, `enrolement`), session partielle de dix minutes sur un cookie à part
  (`kit_preauth`, cantonné à `/api/auth/second-factor`, conservée sous empreinte), TOTP RFC 6238
  (secret chiffré XChaCha20-Poly1305 sous la clé d'instance `TODO_MFA_KEY`, comme kit-actix, lié au
  compte, rotation par `TODO_MFA_KEY_ANCIENNES`, supprimé avec le compte ; pas à usage unique), dix codes de récupération sous empreinte HMAC, verrouillage croissant par
  courriel partagé par mot de passe et code (60 s au cinquième échec, doublé, plafond 1 h,
  `Retry-After`), exigé par défaut (`KIT_SECOND_FACTEUR` = `exige` | `facultatif` | `suspendu`,
  crochet `requisPour` par compte). `POST /api/tokens` n'accepte plus d'identifiants : session
  complète de moins de cinq minutes. Écrans de l'îlot (code, enrôlement, codes de récupération),
  `php bin/account.php reset-second-factor`, règles C1 (jeton depuis la session, `preauthCookie`
  cantonné). Exigences SEC-K35 à SEC-K38, SEC-K06 réécrite, 6 mutants déclarés.
  - **Mesuré** : `e2e-apiplatform` 🟢 (deux temps, cookies, session partielle refusée ailleurs,
    code faux, code de récupération à usage unique, jeton depuis la session seulement, 429 et
    `Retry-After: 60`, remise à zéro par l'outil) ; `visuel` 🟢 avec trois goldens nouveaux (clé et
    codes masqués) ; `unit` (TOTP sur les vecteurs de la RFC, service), `contrat`, `verify`,
    `mutants`, `sast`, `trace-sec` 🟢.
  - **Zone** : code du projet (domaine, application, adaptateurs, HTTP, contrat, îlot, harnais,
    migration 0005) ; aucun fichier du socle.
  - **Cassant** : contrat (`login` rend `LoginView` ; `issueToken` sans corps, `sessionCookie`) ;
    un compte ne se connecte plus sur son seul mot de passe. **Conduite** : appliquer la migration
    0005 ; régénérer le client et reprendre les écrans de l'îlot (ou ceux du projet) ; prévenir les
    utilisateurs, qui enrôlent leur facteur à la connexion suivante (ou régler `facultatif` le
    temps de prévenir) ; tout client qui demandait un jeton avec un mot de passe ouvre une session
    d'abord, ou passe par `php bin/account.php token` ; le harnais du projet se connecte par
    `harness/connexion.py` ou `e2e_session`. **Poser la clé `TODO_MFA_KEY`** (`mfa_key`, 64
    hexadécimaux, `openssl rand -hex 32`, hors dépôt) : sans elle, hors `suspendu`, l'API ne sert
    rien ; `deployer.sh` la tire sur le serveur (`.mfakey`) et l'ajoute à une configuration plus
    ancienne ; un harnais ou un atelier du projet qui pose son propre environnement la tire aussi.
    La sauvegarder avec la configuration : la perdre ferme tous les seconds facteurs. Changer
    `secret` invalide les codes de récupération restants (empreinte sous la clé des jetons).
  - **Reste** : Argon2id pour les mots de passe (foyer#48) ; révocation des sessions et jetons par
    `reset-second-factor` (kit-php n'a pas encore de révocation par compte).

- ⚠️ **Protection par personne (foyer#59, ADR-002 du kit)**, reprise de kit-actix : port
  `Chiffreur` et `CoffreDeCles` (`src/Domain/Protection/`), décorateur `ProtectedTodoRepository`
  et cas d'usage `EffacerPersonne`, `ReenvelopperCles` (`src/Application/Protection/`), adaptateurs
  `local` (développement) et `openbao` (transit, AppRole), coffre de clés MySQL en base séparée
  (`CLES_DB_*`, `database/cles/`). `TODO_PROTECTION=clair` (défaut) ne change rien aux données ;
  `par-personne` chiffre le libellé sous la clé de son propriétaire. Effacement cryptographique
  (`php bin/account.php erase`), rotation (`rewrap`), rejeu du journal (`replay-journal`). Outils de
  la clé maîtresse `harness/secrets/` copiés de kit-actix (nom de clé par défaut `kit-php`).
  Exigences SEC-K40 à SEC-K45, 8 mutants déclarés.
  - **Mesuré** : `e2e-chiffrement` (4 combinaisons HTTP × persistance, variantes
    clair/local/openbao, une clé ouverte une fois par requête, OpenBao arrêté → 503),
    `e2e-effacement`, `e2e-restauration-cle`, `e2e-coffre-serveur` 🟢, ajoutés à `ci.sh` ; témoins
    rouges sur copie jetable (Protecteur qui écrit en clair → `chiffrement` 🔴, effacement sans
    destruction de clé → `effacement` 🔴) ; `integration` (migration 0004, `deleteAllOf` sur CQRS
    et Doctrine), `e2e-smoke`, `e2e-apiplatform` (CQRS et Doctrine) et `deploiement` restent 🟢.
  - **Zone** : code du projet (domaine, application, adaptateurs, `bin/account.php`,
    `harness/ensure-images.sh`, migration 0004, `database/cles/`) ; aucun fichier du socle.
  - **Cassant** : les ports `TodoRepository` (`deleteAllOf($ownerId)`) et `AccountRepository`
    (`delete($id)`) gagnent une méthode, et `Services::todos()` rend le port décoré.
    **Conduite** : tout adaptateur ou faux du projet qui implémente ces ports ajoute la méthode
    (supprimer ce qui appartient au propriétaire, rendre le nombre ou l'existence) ; appliquer la
    migration 0004 (`todos.title` en TEXT ; un agrégat du projet qui protège un champ fait de même
    pour ce champ) ; rester en `clair` tant qu'aucun OpenBao ni coffre n'est prévu (hébergement
    infogéré). Pour passer aux nouveaux standards : ADR-002 du kit, points 2 à 7.
  - **Reste** : courriel chiffré et index aveugle (point 11 de kit-actix), `renew-keys`,
    effacement par l'API (changement de contrat).

- ➕ **ESLint des îlots, au jalon (foyer#85)**, repris de kit-actix. `harness/run-lint.sh` joue
  aussi ESLint 10 sur `frontend-todos/` (eslint-plugin-svelte, typescript-eslint sans typage,
  règles recommandées ; le client généré n'est pas relu), par `harness/lint-front.sh` : image node
  épinglée, sources copiées dans le conteneur, `npm ci` du verrou, JSON converti en SARIF sans
  dépendance (`frontend-todos/scripts/eslint-sarif.mjs`). Rapport
  `harness/rapports/lint/eslint.sarif`, jamais bloquant (réseau requis pour `npm ci`).
  - **Mesuré** : 0 constat sur l'îlot du kit ; témoin (variable inutilisée, `any`, `debugger`) :
    3 constats au rapport, sortie 0. Le gate `plancher` reste vert (SBOM du front : 195
    composants, aucune vulnérabilité).
  - **Zone** : code du projet (`frontend-todos/package.json` et son verrou : six dépendances de
    développement ; `frontend-todos/eslint.config.mjs`, `frontend-todos/scripts/eslint-sarif.mjs`
    et `harness/lint-front.sh`, identiques dans les trois kits ; une ligne de `harness/run-lint.sh`).
  - **Conduite** : reprendre les fichiers et les dépendances (`npm install`) ; trier les constats
    en gate review ; les règles propres au projet s'ajoutent dans sa configuration.
- ⚠️ **`doc-vivante` devient bloquant** (`harness/run-demo.sh`, dans `ci.sh`), comme dans les deux
  autres kits : le parcours de référence filmé et la vitrine doivent passer. Mesuré vert le
  2026-12-20 (10 étapes narrées).
  - **Conduite** : un projet dont l'îlot a changé met à jour `harness/demo/record-todo.mjs` avant
    de reprendre `ci.sh`.
- ➕ **Maquette cliquable** (foyer#82, reprise de kit-actix) : `bash atelier/lancer.sh --maquette`
  monte l'atelier sans base ni back ; `/api` est l'API simulée depuis le contrat (Prism 5.15.10,
  image épinglée), le relais de Vite tient une session fictive. Profils compose `complet` et
  `maquette`, mode affiché par le voyant et la page de pilotage. Le contrat porte un exemple fictif
  par schéma de réponse (client généré inchangé). Gate `maquette` (`harness/e2e-maquette.sh`), dans
  `ci.sh` : vert ; témoin : le contrat sans l'exemple de la liste rougit (« /api/todos ne rend pas
  l'exemple après connexion »). Zone : code du projet ; un projet dérivé ajoute les exemples de
  ses propres schémas.
- ⚠️ **Règle P1 « résidus du kit » dans `verify`** (aligné sur kit-fastapi :
  `harness/residus_kit.py` et son test, identiques à `PORTEE` près, qui ajoute `src`, `bin` et
  `composer.json`). Inopérante dans le kit ; armée dans un projet dérivé dès que son registre
  (`PROJET.md`, `RETROFIT.md` ou `RELEASE.md`) porte l'origine du kit : rouge sur toute variable
  `TODO_*` restante (`TODO_HTTP`, `TODO_PERSISTENCE`, `TODO_PHP_IMAGE`…), hors fichiers du socle.
  Témoin : une copie du kit avec un `PROJET.md` portant `kit-origine:` rougit (19 restes).
  - **Conduite** : renommer les variables `TODO_*` au préfixe du projet (code, harnais,
    composition, déploiement), puis rejouer `verify`. Les variables `KIT_*` ne sont pas visées.
- ⚠️ **C1 par opération servie, contrat servi pour le fuzz et le DAST** (aligné sur kit-fastapi).
  L'adaptateur vanilla déclare les opérations qu'il sert (`Application::OPERATIONS`, avec leur
  schéma de sécurité) et son routeur refuse toute autre en 404 avant de chercher le code. Le gate
  `verify` vérifie, par `harness/verify_c1_p1.py` et `harness/contrat_servi.py` (bibliothèque
  standard, joués sur le poste), que chacune est au contrat sans y être plus ouverte, et écrit les
  opérations que vanilla ne sert pas dans `harness/rapports/contrat/a-servir.txt` ; il vérifie aussi
  que le contrat déclare les deux schémas de sécurité et que toute opération sur les todos exige une
  identité et documente le 401. La cible jetable relève le spec servi (vanilla :
  `Application::openapiServi()` ; apiplatform : `/api/docs.jsonopenapi`), y joue la même règle (un
  écart empêche la cible de démarrer) et écrit `contrat-servi.json`, que le fuzz et le DAST
  importent au lieu du contrat entier (fonction `reduire` identique à kit-fastapi). Mesuré :
  apiplatform sert 12 opérations sur 12, vanilla 8 ; fuzz et DAST verts sur les deux.
  - **Conduite** : un projet qui ajoute une route à vanilla l'ajoute aussi à `OPERATIONS`, sinon
    elle répond 404 ; une route servie hors contrat, ou plus ouverte qu'au contrat, rougit `verify`.
    `python3` est désormais requis sur le poste pour `verify`, `fuzz` et `dast`.
- ⚠️ **DAST en échec fermé** : le verdict passe par `harness/dast_verdict.py` (identique à
  kit-fastapi), qui rougit aussi quand aucune réponse n'est lisible dans le journal de la cible ;
  `harness/cible-router.php` écrit désormais chaque réponse au format d'accès habituel
  (`[cible] "GET /chemin HTTP/1.1" 200`). Témoin : le même journal à l'ancien format rend
  « aucune réponse de la cible lue dans son journal ».
  - **Conduite** : un projet qui a modifié `cible-router.php` reprend ce format de ligne.
- ➕ **Gate `contrat` durci** (aligné sur kit-fastapi) : arbre monté en lecture seule, client
  régénéré hors de l'arbre et comparé octet pour octet, nombre d'opérations et schémas de sécurité
  du contrat vérifiés dans le client. `harness/front-autotest.sh` (identique à kit-fastapi) le
  prouve : copie intacte verte, `api.ts` altéré d'un octet rouge, opération ajoutée au contrat sans
  régénérer rouge ; dans `ci.sh`. Zone : code du projet, à reprendre tel quel.
- ⚠️ **SAST en échec fermé, front analysé** (aligné sur kit-fastapi). Le verdict passe dans
  `harness/sast_verdict.py` (bibliothèque standard, le même que kit-fastapi à `.php` près) : rouge
  aussi sur un tri périmé ou sans raison au `TRIAGE.md`, une exception à une règle
  `sans_exception`, une règle déclarée non chargée, un fichier du produit non analysé, un
  `.semgrepignore` ; `nosemgrep` est désactivé. Nouveau `harness/sast/front.yml` (cinq règles sur
  `frontend-todos/src`, identique à kit-fastapi), témoins par règle (`harness/sast/temoins/`) et
  `harness/sast-autotest.sh` (environ une minute), dans `ci.sh` avec `harness/tests_harnais.py`
  (tests du harnais sans pytest). `public/` n'est plus analysé (contrôleur frontal de deux lignes
  et fichiers construits, dont la source est analysée).
  - **Conduite** : reprendre les fichiers ; un projet qui a des `nosemgrep` ou un `.semgrepignore`
    les remplace par une ligne d'`acceptes.txt` avec sa raison au `TRIAGE.md` ; une ligne
    d'`acceptes.txt` sans raison rougit désormais. Mesuré sur le kit : vert, quatre constats acceptés.
- ⚠️ **DAST actif au plancher : `harness/run-dast.sh`**. OWASP ZAP 2.17.1 (image épinglée par
  empreinte) importe le contrat et attaque la cible jetable du fuzz, un adaptateur par passage
  (`DAST_HTTP=apiplatform|vanilla`, les deux dans `ci.sh`, environ 5 min chacun). Rouge sur une
  règle absente de `harness/dast/acceptes.txt`, sur une réponse 5xx de la cible, ou sans rapport.
  - **Mesuré** : règles informatives 10104 et 10111, et 40014 (JSON servi avec `nosniff`), acceptées
    avec leur raison (`harness/dast/TRIAGE.md`). Une règle 40018 (injection SQL) sur vanilla,
    **corrigée à la cause** : l'adaptateur vanilla remplaçait en silence un `limit` hors contrat
    (`52-2`, `abc`, `0`, `500`) par le défaut, quand apiplatform le refusait en 422 ; vanilla le
    refuse désormais en 422 aussi (`src/Application.php`, contrôle ajouté à `harness/lib-e2e.sh`
    pour les deux adaptateurs). Rejoué vert sur les deux. Témoin : l'identifiant interpolé dans un
    `SELECT` d'une copie, rouge sur les deux adaptateurs (50 et 183 réponses 5xx) ; la règle 40018
    n'est pas levée, c'est le compte des 5xx qui l'attrape.
  - **Correctif** : `harness/cible-jetable.sh` attend la base par TCP et non plus par le socket
    (le serveur temporaire d'initialisation de l'image répondait au socket avant de s'arrêter : la
    migration échouait parfois, cible non démarrée).
  - **Zone** : code du projet (`run-dast.sh`, `harness/dast/`, deux lignes de `ci.sh`) ; pour
    vanilla, `src/Application.php` et `src/Http/Request.php`.
  - **Conduite** : reprendre le script et le tri ; jouer le gate sur chaque adaptateur gardé ;
    trier chaque règle nouvelle (corriger, ou accepter avec sa raison). Un projet qui garde vanilla
    reprend le refus du `limit` hors contrat : un client qui envoyait une valeur hors bornes reçoit
    422 au lieu d'une liste.

- ⚠️ **Fuzz du contrat au plancher : `harness/run-fuzz.sh`**. Schemathesis v4.34.4 (image épinglée
  par empreinte) génère les requêtes depuis `public/openapi.json`, contre une **cible jetable** par
  adaptateur (`apiplatform` et `vanilla`) : `harness/cible-jetable.sh` monte un réseau Docker
  interne, une MySQL en mémoire, un login sans privilège, les migrations et un compte de sonde dont
  le jeton porteur sert au fuzz ; `harness/cible-router.php` journalise le code de chaque réponse
  (le serveur intégré de PHP ne le fait pas pour un routeur). Rouge sur toute réponse 500, sur un
  adaptateur sans passage, ou sans rapport. Ajouté à `ci.sh` (environ deux minutes).
  - **Mesuré** : vert, 12 opérations par adaptateur (1096 requêtes pour apiplatform, 813 pour
    vanilla). QUERY et TRACE sont retirés des méthodes inattendues : le serveur intégré les refuse
    lui-même en 501, avant l'application ; elles restent à éprouver derrière le frontal de l'hébergement. Témoin : la
    borne du libellé élargie au-delà de la colonne, une erreur 500 trouvée, rouge.
  - **Zone** : code du projet (`run-fuzz.sh`, `cible-jetable.sh`, `cible-router.php`,
    `harness/fuzz/`, une ligne de `ci.sh`).
  - **Conduite** : reprendre ces fichiers ; jouer le gate ; corriger chaque 500 à sa cause (une
    borne, une validation), jamais en excluant l'opération.

- ⚠️ **Mutants déclarés : gate `mutants` (`harness/run-mutants.sh`)**, version PHP de celui de
  kit-fastapi (skills/ADR-mutants-declares.md de Foyer). `tests/mutants/catalogue.toml` déclare
  onze mutants tirés de `SEC-K01`, `K02`, `K03`, `K07`, `K08`, `K11`, `K32` et d'une règle suivie
  (longueur minimale du mot de passe), chacun avec sa CWE quand elle est applicable ; chaque
  sélection est une liste de fichiers de test, jouée par le PHPUnit du kit sans base ni réseau.
  `harness/mutants.py` et `harness/mutants-autotest.sh` entrent au **socle** (`socle.sha256`
  régénéré) ; `protege` y admet `SEC-Kxx`. Ajouté à `ci.sh` après `phpunit`.
  - **Mesuré** : onze joués, onze tués ; autotest vert sur ses huit cas (dont un mutant qui ne se
    charge plus : invalide, jamais compté comme tué). Témoin : les deux assertions de refus du test
    de jeton retirées d'une copie, deux survivants non déclarés, rouge. Veille CWE
    (`python3 -I tools/cwe/veille.py statut <projet> --kit php`) : 8 CWE applicables couvertes sur 38.
  - **Zone** : socle (deux fichiers) et code du projet (catalogue, `run-mutants.sh`, deux lignes de
    `ci.sh`).
  - **Conduite** : reprendre le socle et `run-mutants.sh` ; garder les mutants `SEC-Kxx` du
    catalogue, retirer `M-SEC-K32-1` et `M-SEC-K08-1` avec la démonstration ; puis déclarer les
    mutants des exigences du projet (5 au plus par exigence).

- ➕ **Modèle de menaces du kit : `docs/modele-de-menaces.md`**, tests reliés à ses exigences.
  25 exigences `SEC-Kxx` tirées d'ADR-001 et de l'enveloppe HTTP (mêmes numéros que kit-fastapi
  quand l'exigence est la même ; `SEC-K23` à `SEC-K29` propres à ce kit) ; `harness/run-trace-sec.sh`
  lit ce modèle et celui du projet, et cite aussi `harness/integration-todos.php` et les e2e : le
  gate n'est plus « non joué » sur le kit nu.
  - **Mesuré** : 24 exigences citées par un test, 1 tenue par l'analyse statique (`SEC-K16`, motif
    dans `docs/sec-hors-test.md`), 0 sans preuve avec `TRACE_SEC_COMPLET=1`. `SEC-K09` (inscription
    fermée par défaut, aucune migration ne pose de compte) n'avait aucun test : `tests/Unit/ConfigTest.php`.
    Témoins : une citation retirée rougit en mode complet, une citation inconnue rougit toujours.
  - **Zone** : code du projet (le modèle, `docs/sec-hors-test.md`, `harness/run-trace-sec.sh`, un
    identifiant dans le libellé de tests et de contrôles e2e, `tests/Unit/ConfigTest.php`).
  - **À faire** : à l'amorçage, retirer la section « Démonstration » avec le domaine Todo et
    reprendre le cloisonnement dans le modèle du projet, sous ses identifiants.

- ⚠️ **Test de mutation au plancher : `harness/run-mutation.sh`**. Infection 0.35.16 (phar à
  empreinte vérifiée) mute `src/Domain/` et `src/Application/`, jugés par le PHPUnit du kit, dans
  l'image du kit augmentée de PCOV (`harness/mutation/Dockerfile`, construite à la volée), sans
  réseau, sur une copie. Rouge sous `harness/mutation/seuil.txt` (97 %) ou sans rapport. Ajouté à
  `ci.sh` (environ une minute).
  - **Mesuré** : 77,2 % au premier passage (28 survivants sur 123), 97,6 % après les tests ajoutés
    (`tests/Unit/AccountRulesTest.php`, cinq tests dans `AccountTest`, `CreateTodoTest`,
    `ListTodosTest`, `TodoRulesTest`, `TodoTest`) ; trois survivants acceptés avec leur raison
    (`harness/mutation/TRIAGE.md`). Cinq survivants tenaient à la sécurité, dont un jeton réduit à
    son préfixe que rien ne voyait. `AccountRulesTest` retiré d'une copie : 87,8 %, rouge.
  - **Zone** : code du projet (le script, `harness/mutation/`, les tests, une ligne de `ci.sh`).
  - **Conduite** : reprendre le script et le Dockerfile ; jouer le gate ; trier chaque survivant
    (un test, ou une raison dans `TRIAGE.md`) ; écrire le score mesuré du projet comme seuil.
    Reprendre aussi les tests ajoutés, ils valent pour tout projet qui garde le socle d'identité.

- ⚠️ **SAST au plancher : `harness/run-sast.sh`** (décision du PO du 2026-12-20 : niveler les kits sur
  la sécurité outillée de kit-fastapi). Opengrep v2.1.0 (binaire à empreinte vérifiée, exécuté sans
  réseau dans l'image du kit), huit règles PHP locales (`harness/sast/regles.yml`, mêmes
  identifiants que kit-fastapi, plus une analyse de flux des superglobaux), SARIF. Rouge sur un
  constat absent de `harness/sast/acceptes.txt`, sur une règle illisible (Opengrep la saute sans
  changer son code de sortie), ou sans rapport. Ajouté à `ci.sh` (quelques secondes).
  - **Mesuré** : 4 constats au premier passage, tous acceptés (`self::TABLE` concaténé dans
    `Migrator.php`) ; une requête construite avec l'identifiant reçu, posée exprès dans
    `TodoQueries.php`, fait rougir le gate, comme une règle illisible.
  - **Zone** : code du projet (`harness/run-sast.sh`, `harness/sast/`, une ligne de `ci.sh` et de
    `.gitignore`).
  - **Conduite** : reprendre le script, les règles et les deux fichiers de tri ; jouer le gate ;
    pour chaque constat, corriger ou accepter avec sa raison (ligne dans `acceptes.txt`, raison dans
    `TRIAGE.md`). Un projet dont la revue humaine est réelle peut garder ce contrôle au jalon :
    c'est une décision tracée en ADR.

## 2026-11-30 (dans `main` par #72 et #84)

- ➕ **Lint en rapport de jalon** (#56) : `bash harness/run-lint.sh`, ajouté à `ci.sh`, jamais
  bloquant ; PHPStan niveau 5 (image officielle épinglée, JSON) ; rapport dans `harness/rapports/lint/`, à trier en gate review
  (0 constat(s) au premier passage, le 2026-11-30).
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
- 🔒⚠️ **Symfony 7.4.24 et 7.4.25** (2026-11-30) : 12 CVE publiées sur expression-language,
  framework-bundle, http-kernel, routing, security-core, security-http et serializer, toutes
  corrigées dans la branche 7.4 (`composer update 'symfony/*' --patch-only --with-dependencies`).
  - **Zone** : code du projet (`composer.lock`, `src/Http/ApiPlatform/Security/LoginLimiter.php`).
  - **Ce qui casse** : depuis 7.4.24, sur un pare-feu à session (`/api/login`), Symfony n'appelle
    plus `peek()` du limiteur mais seulement `consume()`. Le `consume()` du kit acceptait toujours :
    la limite de 5 essais par compte et par minute **cessait d'agir, sans erreur**. Le gate
    `e2e-apiplatform` l'a vu (6e essai : 401 au lieu de 429).
  - **Conduite** : avant de monter Symfony, reprendre `LoginLimiter.php` (`consume()` compte
    l'essai si `peek()` ne l'a pas fait, une fois par requête) ; puis la commande ci-dessus, puis
    `bash harness/ci.sh`, `e2e-apiplatform` compris ; livrer en séquence B. Retour arrière :
    l'ancien `composer.lock` et l'ancien limiteur ensemble, jamais l'un sans l'autre.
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

- ➕ **Atelier de retouche UX** (#76), même contrat que ceux de kit-actix et kit-fastapi.
  - **Zone** : code du projet : `atelier/`, `harness/structure.sh`, `harness/perimetre.sh`,
    `harness/hooks/`, `harness/e2e-atelier.sh`, `.claude/`, `CLAUDE.md`, `frontend-todos/index.html`
    et `vite.atelier.config.mjs`, `docs/demandes-domaine/MODELE.md`.
  - **Pourquoi** : retoucher l'îlot avec un agent, l'application rechargée, sans que l'architecture
    ni le domaine ne bougent : voyant, fin de tour et commit refusés en rouge ou hors du périmètre.
  - **À faire** : facultatif ; copier ces fichiers, puis `bash harness/e2e-atelier.sh`.
- ➕ **Gate `architecture`** (#76) : sens des dépendances entre couches et un test par cas d'usage,
  en PHP seul (`harness/architecture.php`, `harness/run-architecture.sh`), ajouté à `ci.sh`.
  - **Zone** : code du projet.
  - **À faire** : avant de l'ajouter à sa CI, le jouer, et lister ses propres écarts hérités dans
    `harness/architecture-ecarts.txt` avec leur motif ; sinon la CI passe au rouge.

- 🔒⚠️ **Empreinte des jetons porteurs en HMAC-SHA-256 sous la clé de l'instance** (#68, amendement
  de l'ADR-001).
  - **Zone** : code du projet (`TokenFingerprint`, émission, résolution et révocation des jetons,
    `Config`, deux adaptateurs HTTP).
  - **Pourquoi** : l'empreinte n'était qu'un SHA-256 nu. Une copie de la base suffisait pour
    vérifier un jeton candidat, ou rejouer les empreintes contre une autre instance.
  - **Ce qui casse** :
    - le secret de l'instance (`KIT_SECRET`) devient exigé par les **deux** adaptateurs HTTP, vanilla
      compris : sans lui, l'API répond 503 ;
    - le passage du SHA-256 nu au HMAC **révoque une fois tous les jetons existants** ;
    - changer le secret les révoque à nouveau.
  - **Conduite** :
    - avant : vérifier que le secret est posé sur le serveur (`deployer.sh` le tire s'il manque),
      et prévenir les clients à jeton ;
    - après : chaque client émet un nouveau jeton (`POST /api/tokens`) ;
    - retour arrière : la version précédente ; les jetons émis après la mise à jour n'y sont plus
      reconnus, il faut en réémettre.
- 🔒 **`deployer.sh` refuse un `ALWAYSDATA_SITE` qui ne désigne aucun site** (#41).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `faux-hebergeur.py`). La répétition locale
    (`harness/repeter-deploiement.sh`) gagne aussi son scénario : code du projet.
  - **Pourquoi** : un numéro de site inexistant faisait échouer le redémarrage une fois la base et
    l'utilisateur créés, et laissait l'hébergeur à moitié configuré.
  - **À faire** : remplacer les fichiers du socle. Aucune migration.

## 2026-12-02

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

## 2026-11-18

- ➕ **Création de la base et du site par l'API de l'hébergeur, retour arrière par `revenir.sh`**
  (a5c4d08, #44).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `revenir.sh`, `faux-hebergeur.py`) et code du
    projet (`deployer.sh`).
  - **À faire** : remplacer le socle, puis reporter dans `deployer.sh` l'appel aux gestes communs.
- ➕ **Smoke public allégé et espacé** (925097b) : profil `E2E_PROFIL=public` des deux smokes. Code
  du projet.
- ⚠️ **API Platform de référence, authentification Symfony, déploiement infogéré** (79330ee,
  ADR-001).
  - **Zone** : code du projet.
  - **Ce qui casse** :
    - le contrat passe en 2.0.0, aligné sur API Platform : liste en tableau, `DELETE` → 204, erreurs
      au format problème, 422 ;
    - le défaut devient `TODO_HTTP=apiplatform` ;
    - l'adaptateur vanilla n'accepte plus que le jeton porteur ;
    - chaque tâche porte un propriétaire ;
    - les migrations sont tracées (`php bin/migrate.php`).
  - **Conduite** :
    - avant : sauvegarde de la base, et décision du projet sur le propriétaire des données
      existantes ;
    - pendant : régénérer le client du front depuis le nouveau contrat, et jouer les migrations par
      l'outil ;
    - après : rejouer tous les gates ;
    - retour arrière : le lien de version précédent (bascule atomique) et la sauvegarde.
