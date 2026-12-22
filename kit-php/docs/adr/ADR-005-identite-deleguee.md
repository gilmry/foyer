# ADR-005 — Identité déléguée (OpenID Connect), par les deux adaptateurs HTTP

- **Statut** : accepté le 2026-12-22 (nivellement des kits, vague 5)
- **Date** : 2026-12-22
- **Issues** : nivellement des trois kits sur la sécurité outillée ; transposition de l'ADR-006 de
  kit-fastapi et de l'identité déléguée de kit-actix
- **Amendé** le 2026-12-22 (vague 6) : servie aussi par l'adaptateur vanilla (section « Adaptateur
  vanilla », qui remplace l'écart motivé d'origine)
- **Exigences** : SEC-K50, SEC-K51 (`docs/modele-de-menaces.md`)
- **Couches touchées** : Domain (`Identity/`), Application (`ConnecterIdentiteDeleguee`), Adapter
  (`Identity/OidcClient`, dépôt des comptes), Http (API Platform : `IdentiteGuard`, routes
  `oidcStart`, `oidcCallback`, `authConfig` ; vanilla : `Application`, sessions `OuvrirSession`,
  `ResoudreSession`, `FermerSession`, `PdoSessionRepository`), migrations `0009_identite_deleguee`
  et `0010_sessions_deleguees`, contrat, îlot, harnais (`e2e-oidc.sh`, `integration`, `mutants`)

## Contexte

kit-actix et kit-fastapi savent confier l'identité à un fournisseur OpenID Connect
(`TODO_IDENTITE=oidc`) : l'organisation garde ses comptes, son second facteur et ses départs chez
elle, le produit n'a plus de mot de passe à protéger. kit-php n'avait que l'identité interne
(ADR-001, ADR-003). Le nivellement aligne le comportement observable : même mode, mêmes routes
fermées, même santé, même écran délégué dans l'îlot, même gate contre un Keycloak de dev.

## Décision

1. **Mode** `TODO_IDENTITE=oidc` (défaut `interne`), réglé par `OIDC_ISSUER`, `OIDC_CLIENT_ID`,
   `OIDC_CLIENT_SECRET` (fichier d'environnement, jamais en argument ni dans le dépôt),
   `OIDC_REDIRECT_URI` et, pour un fournisseur joint par un autre nom que celui qu'il publie,
   `OIDC_ISSUER_INTERNE`. Configuration incomplète : refus de démarrer (503) ; émetteur ou retour
   en `http` derrière une adresse publique `https` : refus. L'inscription locale est fermée d'office.
2. **Flux** : code d'autorisation, client confidentiel (Basic), **PKCE S256**, `state` et `nonce`
   tirés à chaque départ. La demande en cours vit en base (`oidc_requests`), l'état **en empreinte
   SHA-256 seulement**, dix minutes ; le retour la consomme sous transaction (`SELECT … FOR UPDATE`
   puis `DELETE`) : usage unique, même sous deux retours simultanés. PHP ne garde rien entre deux
   requêtes : la base est le seul endroit commun aux processus.
3. **Jeton d'identité** : signature vérifiée par `firebase/php-jwt` (v7, licence BSD-3-Clause,
   vérifiée dans `vendor/firebase/php-jwt/composer.json` ; la v6 est refusée par Composer pour un
   avis de sécurité) contre le jeu de clés publié, **algorithmes asymétriques seulement** (RS256,
   RS384, RS512, ES256, ES384, PS256 ; ni `none`, ni HMAC, sinon le secret du client deviendrait
   une clé de signature), identifiant de clé connu exigé. Les revendications sont vérifiées par des
   règles pures du domaine (`OidcRules`) : émetteur, audience (et `azp` si plusieurs), échéance
   (tolérance 30 s), nonce à temps constant, `email_verified: false` refusé.
4. **Compte** : désigné par (émetteur, sujet), créé à la première connexion, **jamais rattaché par
   le courriel** à un compte interne (un fournisseur qui laisse changer le courriel donnerait le
   compte). Le compte délégué n'a ni mot de passe ni index de courriel : il ne s'ouvre que par le
   fournisseur ; `findByEmail` ne le rend jamais. Une contrainte `CHECK` de la base interdit un
   compte à la fois interne et délégué. Le courriel reste chiffré sous la clé de la personne aux
   nouveaux standards (ADR-002).
5. **Session** : le retour ouvre la **même session** que l'identité interne (cookie `kit_session`,
   `LOGIN_COMPLET`) ; contrôle d'origine, durée de vie, jeton porteur depuis une session récente :
   inchangés. La déconnexion rend `{endSessionUrl}` (200) pour fermer aussi la session chez le
   fournisseur ; en identité interne elle reste 204.
6. **Routes** : en `oidc`, connexion, inscription et les trois routes du second facteur rendent
   **403** (le second facteur est celui du fournisseur ; santé `secondFactor: delegue`) ; en
   `interne`, les routes déléguées rendent 404. `authConfig` annonce le mode à l'îlot. Les deux
   navigations (`oidcStart`, `oidcCallback`, succès en 303) sont au contrat ; le client généré les
   expose dans `navigations`, l'îlot y envoie le navigateur sans URL en dur.
7. **Fournisseur injoignable** : au retour, redirection vers `/#connexion-indisponible` sans
   session ; au départ, 503 au format problème. Refus du fournisseur ou retour invalide :
   `/#connexion-refusee`, sans détail.

## Adaptateur vanilla (amendement du 2026-12-22)

La première version refusait `TODO_IDENTITE=oidc` avec `TODO_HTTP=vanilla` (503 au démarrage) :
l'identité déléguée y demandait un mécanisme de session écrit à la main. kit-fastapi et kit-actix
la servent sur leurs deux adaptateurs HTTP ; le nivellement fait de même, avec le **même contrat**
observable qu'apiplatform, prouvé par la même liste d'assertions du gate `oidc` :

1. Mêmes navigations (`oidcStart` en 303, ou 503 si le fournisseur est injoignable ; `oidcCallback`
   en 303 vers `/`, `/#connexion-refusee` ou `/#connexion-indisponible`, sans cookie en cas
   d'échec), même demande à usage unique (le même `OidcClient`, la même table `oidc_requests`),
   même rattachement par (émetteur, sujet) (`ConnecterIdentiteDeleguee`).
2. Même santé (`auth: [session, bearer]`, `secondFactor: delegue`) et même `authConfig` : l'îlot
   choisit son écran sans savoir quel adaptateur répond.
3. Connexion par mot de passe, inscription et second facteur du kit : 403.
4. **La session** (SEC-K51) : PHP sans framework ne garde rien entre deux requêtes, et un jeton
   porteur dans une adresse ou un fragment est écarté (historique, journaux, en-tête Referer :
   l'alternative « jeton dans le navigateur » écartée aussi par l'ADR-006 de kit-fastapi). Le
   cookie `kit_session` (même nom, HttpOnly, SameSite=Strict, Secure en https) ne porte qu'un aléa
   préfixé `kses_` ; la table `web_sessions` (migration 0010) n'en garde que l'empreinte HMAC, la
   clé de l'instance étant celle des jetons porteurs. Mêmes bornes qu'apiplatform : `session_idle`
   d'inactivité, `session_max` depuis l'ouverture ; refusée si elle précède la révocation des accès
   du compte (SEC-K48) ou si le compte ne se lit plus (SEC-K49) ; détruite en base à la
   déconnexion. Une session vanilla ne s'ouvre QUE par le fournisseur : l'identité interne en
   vanilla reste au jeton porteur seul (ADR-001 §6), sans limitation d'essais à réécrire.
5. CSRF : une requête non sûre sans en-tête Authorization doit porter une origine admise (403),
   par la même règle qu'apiplatform (`TodoApp\Http\Origine`, partagée par `OriginGuard`).
6. Un jeton porteur s'émet depuis une session de moins de cinq minutes (`POST /api/tokens`, 201),
   jamais depuis un autre jeton ; la déconnexion rend l'adresse de fin de session du fournisseur.
7. Le gate `verify` (C1) juge aussi `Application::OPERATIONS_DELEGUEES` contre le contrat ; en
   identité interne, `OPERATIONS` gagne seulement `GET /api/auth/config` (`interne`, sans
   inscription), comme apiplatform ; fuzz et DAST, joués en identité interne, la sondent. Le
   routeur applique la sécurité de chaque opération : `DELETE /api/tokens/current` sans jeton
   porteur, 400 ; `POST /api/logout` sans session valide, 401 (comme apiplatform). vanilla charge les
   dépendances Composer en mode `oidc` seulement (`firebase/php-jwt`) ; sans elles, 503.

## Conséquences

- Migration `0009_identite_deleguee` : `password_hash` et `email_index` deviennent facultatifs,
  colonnes `external_issuer`, `external_subject` (unicité), table `oidc_requests`. La descente est
  refusée tant qu'un compte délégué existe (il perdrait toute porte d'entrée).
- Changement cassant pour un client qui attendait toujours 204 à la déconnexion : en `oidc`
  seulement, 200 avec un corps. En identité interne, rien ne change.
- Migration `0010_sessions_deleguees` : table `web_sessions` (empreinte, compte, deux instants),
  effacée avec le compte (clé étrangère en cascade) ; réversible (les sessions vanilla tombent).
- Le gate `oidc` (`harness/e2e-oidc.sh`) prouve le parcours contre Keycloak 26.4.2 (image épinglée,
  conteneur et port propres à kit-php), dans un vrai navigateur pour l'écran délégué. Il est joué
  par `harness/ci.sh`, comme dans kit-fastapi (il demande le réseau pour l'image Keycloak).
- Les règles des revendications et le rattachement sont jugés par des mutants (M-SEC-K50-1 à 5).
