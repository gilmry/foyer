# ADR-005 — Identité déléguée (OpenID Connect), par l'adaptateur API Platform

- **Statut** : accepté le 2026-12-22 (nivellement des kits, vague 5)
- **Date** : 2026-12-22
- **Issues** : nivellement des trois kits sur la sécurité outillée ; transposition de l'ADR-006 de
  kit-fastapi et de l'identité déléguée de kit-actix
- **Exigence** : SEC-K50 (`docs/modele-de-menaces.md`)
- **Couches touchées** : Domain (`Identity/`), Application (`ConnecterIdentiteDeleguee`), Adapter
  (`Identity/OidcClient`, dépôt des comptes), Http (API Platform : `IdentiteGuard`, routes
  `oidcStart`, `oidcCallback`, `authConfig`), migration `0009_identite_deleguee`, contrat, îlot,
  harnais (`e2e-oidc.sh`, `integration`, `mutants`)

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

## Écart motivé : pas d'identité déléguée sur l'adaptateur vanilla

vanilla ne sert que le **jeton porteur** (ADR-001 §6, SEC-K29) : pas de session, pas de cookie,
pas de redirection de connexion. L'identité déléguée y demanderait un second mécanisme de session
écrit à la main, en double de celui de Symfony, pour un adaptateur dont la raison d'être est
d'être minimal. `TODO_IDENTITE=oidc` avec `TODO_HTTP=vanilla` est donc **refusé au démarrage**
(503), et le gate `oidc` le vérifie. Un projet en vanilla qui veut l'identité déléguée passe par
apiplatform.

## Conséquences

- Migration `0009_identite_deleguee` : `password_hash` et `email_index` deviennent facultatifs,
  colonnes `external_issuer`, `external_subject` (unicité), table `oidc_requests`. La descente est
  refusée tant qu'un compte délégué existe (il perdrait toute porte d'entrée).
- Changement cassant pour un client qui attendait toujours 204 à la déconnexion : en `oidc`
  seulement, 200 avec un corps. En identité interne, rien ne change.
- Le gate `oidc` (`harness/e2e-oidc.sh`) prouve le parcours contre Keycloak 26.4.2 (image épinglée,
  conteneur et port propres à kit-php), dans un vrai navigateur pour l'écran délégué. Il est joué
  par `harness/ci.sh`, comme dans kit-fastapi (il demande le réseau pour l'image Keycloak).
- Les règles des revendications et le rattachement sont jugés par des mutants (M-SEC-K50-1 à 5).
