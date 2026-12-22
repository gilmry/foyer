# ADR-006 — Identité déléguée : OpenID Connect, code d'autorisation avec PKCE, mené par le serveur

- **Statut** : proposé le 2026-12-21, à accepter par le superviseur (relecture de sécurité indépendante avant fusion)
- **Date** : 2026-12-21
- **Issues** : nivellement des trois kits (kit-actix est la référence : `src/adapter/oidc.rs`, `harness/e2e-oidc.sh`)
- **Couches touchées** : Domaine (`ExternalIdentity`, ports des comptes), Application (`LogInDelegated`, `LogIn`), Adapter (client OpenID Connect, persistance ×2, protection par personne), Http (FastAPI et Starlette), migration 0007, contrat OpenAPI, client généré, harnais

## Contexte

Une organisation qui a déjà un fournisseur d'identité (Keycloak, ou tout fournisseur OpenID
Connect) veut que ses membres s'y connectent une fois, avec la politique de mots de passe et le
second facteur qu'elle y règle. kit-actix sait le faire depuis `TODO_IDENTITE=oidc` ; kit-fastapi
non. Un projet dérivé de kit-fastapi devait donc réécrire l'authentification, ou garder des mots de
passe que l'organisation ne contrôle pas. Le nivellement des kits demande la même conduite, les
mêmes routes, le même gate.

## Décision

### 1. Un mode d'identité par instance, `interne` par défaut

`TODO_IDENTITE` vaut `interne` (défaut : mot de passe, puis second facteur, ADR-001 et ADR-003) ou
`oidc`. Toute autre valeur refuse le démarrage. Sous `oidc`, la configuration exige `OIDC_ISSUER`,
`OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET` et `OIDC_REDIRECT_URI`, en `https://` hors développement ;
`OIDC_URL_INTERNE` (facultative) est la base par laquelle **le serveur** joint le fournisseur quand
elle diffère de celle du navigateur. `GET /api/auth/config` (publique) dit au front quel écran
montrer : `{"mode": "oidc", "registration": false}`. En mode `interne`, les routes du flux
répondent 404.

### 2. Le flux : code d'autorisation, PKCE S256, mené par le serveur

`GET /api/auth/oidc/start` tire un **état**, un **vérificateur PKCE** et un **nonce** (32 octets
d'aléa chacun), range la demande et redirige (303) vers le fournisseur avec le défi S256.
`GET /api/auth/oidc/callback` consomme la demande **d'un seul geste** (`DELETE … RETURNING`),
échange le code contre les jetons (secret du client en `client_secret_basic`, vérificateur PKCE),
vérifie le jeton d'identité, puis ouvre une session **complète**, la même qu'en mode interne
(cookie `HttpOnly`, `SameSite=Strict`, `__Host-` en HTTPS). Le navigateur ne voit jamais ni le code
échangé, ni le jeton d'identité, ni le secret du client.

- La demande vit en base (`oidc_requests`, migration 0007) et non en mémoire : elle survit à un
  redémarrage et tient avec plusieurs processus. L'état n'y est rangé qu'en **empreinte** SHA-256 ;
  une demande vaut **dix minutes** et ne sert **qu'une fois**, même si l'échange échoue ensuite.
- La table appartient à l'adaptateur, comme `schema_migrations` : psycopg l'écrit quelle que soit la
  persistance choisie (`cqrs` ou `orm`).
- Un retour refusé (demande inconnue, rejouée, échue ; jeton rejeté ; courriel non vérifié) renvoie
  à `/#connexion-refusee`, sans cookie ; un fournisseur injoignable pendant l'échange, à
  `/#connexion-indisponible`. Le détail va au journal, jamais le code ni l'état. Un fournisseur
  injoignable **au départ** répond 503.
- Le client ne suit aucune redirection du fournisseur et attend dix secondes au plus.

### 3. Le jeton d'identité est vérifié ici, par joserfc

La bibliothèque est **joserfc 1.8.0**, licence **BSD-3-Clause** (lue dans les métadonnées du paquet,
`joserfc-1.8.0.dist-info/licenses/LICENSE`, le 2026-12-21), le module JOSE d'Authlib, du même
auteur ; installée depuis le verrou, par empreinte. Elle décode et vérifie ; la politique est ici :

- signature par une **clé publique du fournisseur** (`jwks_uri` de la découverte, relue au plus
  toutes les dix minutes, ou tout de suite si le jeton porte un identifiant de clé inconnu) ;
- **algorithmes asymétriques seulement** (RS256/384/512, ES256/384, PS256) : ni `none`, ni HMAC, qui
  ferait du secret du client une clé de signature ;
- émetteur = `OIDC_ISSUER` (la découverte qui annonce un autre émetteur est refusée), audience =
  `OIDC_CLIENT_ID`, sujet présent, non échu (30 s de tolérance), **nonce** de la demande ;
- un courriel que le fournisseur dit **non vérifié** (`email_verified: false`) est refusé.

### 4. Un compte délégué est désigné par (émetteur, sujet), jamais par son courriel

Le compte est retrouvé par `(external_issuer, external_subject)`, unique, et créé à la première
connexion. Il n'a **ni mot de passe ni index de courriel** : une contrainte de la base interdit le
compte hybride. Il ne rencontre donc jamais un compte interne au même courriel (un fournisseur qui
laisse choisir son courriel ne prend pas un compte du kit), et `LogIn` le refuse comme un compte
inconnu, au même coût. Sous la protection par personne (ADR-005), son courriel est chiffré sous sa
clé comme les autres, sans index aveugle ; la réécriture ne lui en donne jamais. La migration 0007
est réversible ; son `.down.sql` refuse tant qu'un compte délégué existe.

### 5. Coexistence avec le second facteur : le fournisseur le porte

Sous `oidc`, le second facteur est celui du fournisseur (passkeys, TOTP, selon sa politique) :

- `POST /api/auth/login` et `POST /api/auth/register` répondent **403**, quel que soit le corps ;
  l'inscription est fermée (`registration: false`) ;
- les routes du second facteur (`/api/auth/second-factor/…`) répondent **403** ;
- `GET /api/health` rapporte `secondFactor: delegue` ; `TODO_MFA_KEY` n'est plus exigée ;
- `POST /api/auth/logout` révoque la session locale et rend `endSessionUrl`, la fin de session chez
  le fournisseur (`end_session_endpoint` de la découverte), où le front envoie le navigateur.

Le jeton porteur reste délivré depuis une session récente (ADR-001), donc par le fournisseur.

## Conséquences

- Deux routes de redirection au contrat (`oidcStart`, `oidcCallback`) : le client généré les porte
  en **navigations** (`navigations.oidcStart`, `location.assign`), jamais en appels ; le générateur
  et le gate `contrat` les comptent.
- Exigences SEC-K46 à SEC-K49 au modèle de menaces ; cinq mutants déclarés.
- Gate **`oidc`** (`harness/e2e-oidc.sh`) : Keycloak de développement (image figée par empreinte, la
  même que kit-actix), royaume, secret du client et mots de passe tirés à chaque exécution, sur les
  **deux** adaptateurs HTTP ; refus au retour, courriel non vérifié, pas de rattachement par
  courriel, fournisseur injoignable (conteneur suspendu), coexistence avec le second facteur, aucun
  secret en base ni au journal.
- Le front choisit son écran sur `authConfig` (rendu conditionnel, comme kit-actix) : sous `oidc`,
  un seul bouton « Se connecter », qui suit la navigation `oidcStart` du client généré ; ni mot de
  passe ni lien d'inscription ; un retour en échec (`#connexion-refusee`,
  `#connexion-indisponible`) montre un message sans détail ; la déconnexion suit `endSessionUrl`.
  Le gate `oidc` le joue dans Chromium (`harness/visual/oidc.mjs`), captures dans
  `harness/rapports/oidc/`. Le lien « Créer un compte » n'est montré que si l'inscription est
  ouverte.

## Alternatives écartées

- **Authlib** (client complet) : plus de surface que le besoin ; joserfc en est le seul module
  utile ici.
- **Jeton dans le navigateur** (flux implicite, ou SPA avec PKCE public) : expose le jeton
  d'identité au script de la page ; la session opaque du kit reste la seule chose que le navigateur
  porte.
- **Rattachement par courriel** à un compte interne existant : prise de compte dès qu'un
  fournisseur laisse choisir le courriel.
- **Demandes en mémoire** : perdues au redémarrage, fausses dès deux processus.
