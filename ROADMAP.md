# Roadmap par capacité

> État au **2026-11-29**. Cette page est la roadmap par capacité de Foyer lui-même, au sens où
> BMAD en produit une pour chaque projet : ce que la méthode, les trois kits et la plateforme Sluis
> savent faire, ce qui est prouvé, et ce qui vient ensuite.

**Règle de tenue.** Une PR qui change l'état d'une capacité met cette page à jour dans le même
commit. Une case n'avance que **sur preuve** : un gate qui passe, ou une preuve datée et nommée.
« Écrit » n'est pas « prouvé ». Chaque issue ouverte porte une étiquette `capacité:<slug>` et un
jalon d'horizon ; une issue sans capacité est à rattacher ou à fermer.

## Priorité du PO : la retouche UX et le cockpit d'abord

Décision du 2026-11-29. Avant le reste de la roadmap, dans cet ordre :

1. **La retouche UX dans kit-actix** (C11) : l'UI émerge du domaine, l'atelier du kit la retouche
   dans le périmètre de l'îlot, gardé par trois verrous (voyant, fin de tour et commit refusés en
   rouge) ; un changement de contrat ou de domaine est arbitré (#73, gate `atelier` #62), puis le
   réseau sortant de l'agent borné (#74, prouvé le 2026-11-30 dans les trois kits).
2. **La décision de méthode** : pas de vibe coding en amont ; la retouche UX vient à la fin, une
   exploration entre par le rétrofit ; ADR, skill et decks alignés (#77).
3. **Le même atelier dans kit-fastapi** (#75) et **kit-php** (#76), prouvés par leur gate
   `atelier` le 2026-11-30.
4. **L'UI Foyer v0** (C12) : piloter le pilote depuis la page de l'atelier, un projet, en local
   (#78, ADR-005 de kit-actix).
5. **Le cockpit v0** (C12) : un signal instancie le pilote, liste des instances (#79, ADR-007) ;
   construit dans `pilote/ui/cockpit/`, prouvé par ses gates le 2026-11-29, sur un poste ; puis le
   portefeuille, qui lit l'en-tête machine du registre de chaque produit.

Le reste suit ses horizons ci-dessous. Une exposition sur internet de l'atelier ou de l'UI attend
toujours le second facteur (#46).

## Les horizons : des déclencheurs, pas des dates

On ne promet pas de calendrier. Chaque horizon s'ouvre sur un **événement**, comme les paliers de
la plateforme (ADR-044 de Sluis) : on ne construit pas avant que le déclencheur l'exige.

| Horizon | S'ouvre quand | Palier Sluis | Jalon GitHub |
|---|---|---|---|
| **H0 · Fermer l'ouvert** | maintenant | 0 · tenir proprement ce qui tourne | `H0 · Fermer l'ouvert` |
| **H1 · Premiers comptes réels** | le premier SaaS ouvre des comptes sur internet | 1 · Keycloak, passkeys | `H1 · Premiers comptes réels` |
| **H2 · Premier revenu** | un premier paiement est encaissé | 2 · K3s, Flux, CloudNativePG, OpenBao | `H2 · Premier revenu` |
| **H3 · Croissance** | des clients engagés, puis une charge | 3 et 4 · éclatement des zones, trois nœuds | `H3 · Croissance` |

## Vue d'ensemble

Légende : ✅ prouvé · 🟡 partiel · ✍️ écrit, pas prouvé · ⬜ absent · — sans objet.

| # | Capacité | Méthode | actix | fastapi | php | Sluis | Prochain pas |
|---|---|---|---|---|---|---|---|
| C1 | Concevoir | ✅ | — | — | — | — | H1 |
| C2 | Fabriquer et gates plancher | ✅ | 🟡 | 🟡 | 🟡 | ✅ | H0, H1 |
| C3 | Contrat API et îlots | ✅ | ✅ | ✅ | ✅ | — | entretien |
| C4 | Identité et accès | ✅ | 🟡 | 🟡 | 🟡 | 🟡 | H0, H1 |
| C5 | Protection par personne et secrets | ✅ | ✅ | ⬜ | ⬜ | 🟡 | H2 |
| C6 | Livrer sur un hébergement infogéré | ✅ | ✅ | ✅ | ✅ | — | H0 |
| C7 | Héberger sur Sluis | ✅ | 🟡 | ⬜ | ⬜ | 🟡 | H0, H2 |
| C8 | Exploiter | ✍️ | 🟡 | 🟡 | 🟡 | 🟡 | H1, H2 |
| C9 | Cycle de vie des données | ✍️ | 🟡 | ⬜ | ⬜ | — | H1 |
| C10 | Conformité | ✅ | ✍️ | ⬜ | ⬜ | 🟡 | H1, H3 |
| C11 | Retoucher l'UX | ✍️ | 🟡 | 🟡 | 🟡 | — | **priorité** |
| C12 | Piloter et cockpit | ✅ | ✍️ | — | — | — | **priorité**, H1 |
| C13 | Agents et workflows | ✍️ | ⬜ | 🟡 | ⬜ | — | H1 |
| C14 | Supports pédagogiques | ✅ | — | — | — | — | entretien |

## H0 en une liste : ce qui est ouvert maintenant

**Décisions du PO, tranchées le 2026-11-29.**

- Fusions : l'ADR d'alignement k3d / K3s (Foyer #54, Sluis #116), puis la PR kit-actix #55 (ferme #32), puis cette roadmap.
- ADR-002 à 007 du kit-actix : **acceptés**, palier régulé compris.
- ADR-001 de kit-fastapi : **accepté** avec ses amendements. ADR-001 de kit-php : **accepté**, puis amendé le 2026-11-29 : empreinte des jetons en HMAC avec clé d'instance, comme kit-fastapi (#68).
- Côté Sluis : l'ADR-046 est confirmée ; les PR #106 (socle sécurité) et #115 (plateforme du palier 2) passent en revue.

**Reste ouvert côté PO** : le renouvellement de l'ADR-007 de Sluis (dérogation des bacs à sable, fenêtre close le 2026-11-27), à approuver par la voie Tier 1. Aucun bail de bac à sable n'est accordé avant.

**Travail d'agent.**

- #57 : fait le 2026-11-29. Le pod était tué par manque de mémoire (OOMKilled à 128 Mi : 8 workers, 19 MiB par hachage Argon2) ; limite à 256 Mi, sonde de vie sur `/api/health`, gate `k8s` vert sans aucun redémarrage.
- #41 : les créations par l'API et `revenir.sh` sont prouvées chez l'hébergeur le 2026-11-29. Reste
  la phase L de bout en bout sur un projet réel.
- #9 : rejouer le plancher aligné dans la sandbox. #25 : fait sur `dev` le 2026-11-30 (`pilote/gates/ci-complet.sh`, condition de sortie de la phase 3) ; reste le mode publication, facultatif.
- `KITS.md` : la ligne d'authentification de kit-actix change à la fusion de #55.

## Les capacités

### C1 · Concevoir

BMAD (pipeline TOGAF A–F, `bmad/`), le cadrage produit en phase A (stratège produit, chercheur UX,
DPO, veilleur réglementaire, juriste), le pilotage en phase A bis (`pilote/roles/pilotage.md`) et
l'abaque de coût (`skills/abaque-cout-capacite.md`).

- **État** : la méthode est écrite et jouée sur des projets réels. Les constantes de l'abaque attendent des relevés.
- **H1** : relever les minutes d'arbitrage et les diffs ouverts sur les premières bascules, pour caler l'abaque (#7, partagé avec C12).

### C2 · Fabriquer et gates plancher

Cycle rouge / vert / bleu avec ses gardiens de tags (`skills/cycle-dev.md`), plancher et exigence
de jalon (`skills/gates.md`), contrat de gates (`pilote/gates/README.md`), gabarits CI
(`tools/gates/`).

- **Kits** : tests, e2e, visuel, secrets, migrations réversibles, pureté et contrat passent dans les trois. Le **plancher** est complet depuis le 2026-11-30 (#56) : gate `plancher` dans les trois (secrets par Gitleaks, SBOM CycloneDX du back et du front par Trivy depuis les verrous, rattachés au commit ; SCA en rapport de jalon), et scan de l'image livrée dans le gate `k8s` de kit-actix (rouge sur critique ou haute corrigeable, exception datée pour une faille non atteignable de la base distroless). Le premier passage a trouvé, et fait corriger en versions de correctif : 12 CVE de Symfony (kit-php), vite, devalue et source-map-js (les trois îlots), rustls (kit-actix). La montée de Symfony a elle-même cassé sans bruit la limite des essais de connexion, vue par le gate `e2e-apiplatform` et corrigée dans `LoginLimiter`. Le lint suit le même jour, en rapport de jalon jamais bloquant (`harness/run-lint.sh` : clippy, ruff, PHPStan). Reste : le lint des îlots (ESLint, qui demande d'ajouter des paquets à chaque îlot), et jsonwebtoken monté en 10 le 2026-11-30 (#80). Les exceptions datées du scan d'image de kit-actix sont retirées le 2026-12-29 : base distroless passée à Debian 13 (#81).
- **Sluis** : il juge le dépôt cible par son contrat. Les gabarits portent ses noms de job (34.7a et 34.7b fusionnées).
- **H0** :
  - #9 : rejouer le plancher aligné dans la sandbox ;
  - #25 : `harness/ci.sh` est la condition de sortie de la phase 3 du rétrofit, vérifiée par
    `pilote/gates/ci-complet.sh` (présent, arrêt au premier rouge, aucun gate déclaré oublié) ;
    les trois kits la passent. Sans CI hébergée, le vert local rattaché au commit suffit à
    arbitrer une promotion. Reste, facultatif : publier ce vert comme statut de commit.
- **H1** :
  - #56 : le lint des îlots (ESLint) ; plancher, scans et lint des back faits le 2026-11-30 ;
  - rejouer le témoin « un dépôt généré par `depot-cible-sluis` est jugé conforme ».

### C3 · Contrat API et îlots

OpenAPI → client généré → gate `contrat` ; Astro et îlots Svelte (`skills/contrat-api.md`).

- **État** : prouvé dans les trois kits.
- **Écart de conception** (2026-12-02) : BMAD pouvait sortir sans fichier de contrat, un ADR le renvoyant à la génération depuis le code ; le Validateur exige désormais le fichier (`skills/contrat-api.md`, élément 0). Pas encore de gate qui le vérifie mécaniquement à la sortie de BMAD.
- **Suite** : entretien. Chaque nouvelle capacité (agents, export) passe par le même contrat.

### C4 · Identité et accès

- **Kits** :
  - les trois kits ont Argon2id, la session par cookie, le jeton porteur, une limite d'essais et le cloisonnement par propriétaire, doublé d'une seconde barrière en base (RLS PostgreSQL ; vue `CHECK OPTION` à deux comptes sous MariaDB) ;
  - les trois ont l'identité déléguée OIDC au choix (gate `e2e-oidc` avec Keycloak, joué sur les deux adaptateurs HTTP de chaque kit) ;
  - **les trois ont le second facteur** (nivellement du 2026-12-22, branches `kits/nivellement-*`, à fusionner) : TOTP avec refus du rejeu, codes de récupération, verrouillage croissant, jeton porteur seulement depuis une session récente, secret sous une clé d'instance (ADR-009 de kit-actix). Codes de récupération sous HMAC à clé d'instance dans les trois (Argon2id écarté : dix vérifications lentes par essai feraient un déni de service).
- **Sluis** : un Keycloak unique, un realm par SaaS et des passkeys arrivent au palier 1.
- **H0** :
  - #32 se ferme avec la fusion de #55 ;
  - ADR-001 acceptés le 2026-11-29 ; kit-php aligné sur kit-fastapi le même jour (#68) : empreinte HMAC-SHA-256 des jetons, clé dérivée du secret de l'instance, exigé désormais par les deux adaptateurs.
- **H1** (#46 et ses filles #47, #48) :
  - second facteur TOTP avec refus du rejeu ;
  - codes de récupération ;
  - verrouillage croissant ;
  - liens à usage unique.

  Le premier point à lever : un jeton ne doit jamais être délivré sur le seul mot de passe. L'ADR-005 de kit-actix exige le second facteur avant toute exposition de l'UI Foyer.

### C5 · Protection par personne et secrets

Une clé par personne, l'effacement cryptographique, SOPS et age, OpenBao.

- **Kits** :
  - kit-actix est prouvé (ADR-002 ; gates `e2e-chiffrement`, `e2e-effacement`, `e2e-restauration-cle`, `e2e-coffre-serveur`), sur des clés **temporaires** ;
  - kit-fastapi et kit-php l'ont rejoint au nivellement du 2026-12-22 (#59, mêmes gates ; courriel chiffré et index aveugle dans les trois).
- **Sluis** : épopée de l'étape 5, backend chiffré avec une clé par personne (Sluis #48) ; campagne de mesure lancée par le noyau (Sluis #104).
- **Restes nommés** :
  - pas de TLS entre l'application et OpenBao ;
  - le spike tourne en mode dev ;
  - les clés de production se posent au premier déploiement protégé, pas avant.
- **H2** : #59, porter la protection dans kit-fastapi et kit-php.

### C6 · Livrer sur un hébergement infogéré (phase L)

Skill `deploiement-heberge-infogere`, rôle `deployeur-heberge`, phase L des parcours `nouveau` et
`release`, cible de déploiement lue au registre.

- **État** :
  - les trois kits sont déployés et prouvés chez l'hébergeur depuis le 2026-11-18 (PR #40) ;
  - la phase L et le redéploiement autonome sont écrits et livrés (#42, #43, #44, #45, fermées).
- **Prouvé chez l'hébergeur le 2026-11-29** (kit-php, #41) : création du site par l'API, deux
  passes, `revenir.sh` qui rend la version précédente, site supprimé ensuite. `deployer.sh` refuse
  désormais un numéro de site (`ALWAYSDATA_SITE`) qui n'existe pas, avant toute création.
- **H0** : #41, reste à jouer chez l'hébergeur :
  - les pannes provoquées ;
  - l'arrêt pour inactivité ;
  - la phase L de bout en bout sur un projet réel.
- **Risque connu** : l'adresse du poste se fait bloquer après des smokes enchaînés.

### C7 · Héberger sur Sluis

K3s par zone, Flux, CloudNativePG et OpenBao ; le poste répète la production par k3d
(`skills/ADR-alignement-k3d-k3s.md`, accepté le 2026-11-29) ; dépôt cible jugé par Sluis
(`skills/depot-cible-sluis.md`).

- **Kits** :
  - kit-actix a un gate `k8s` sur k3d : zones, réseau fermé, effacement, reconstruction depuis une clé age (ADR-004) ;
  - mais **pas encore Flux** ;
  - kit-fastapi et kit-php ont le même gate depuis le nivellement du 2026-12-22, Trivy sans exception (image distroless Debian 13 pour kit-fastapi, alpine mise à jour pour kit-php) ;
- **Sluis** : la feuille de route en huit étapes (ADR-033), avec ses épopées Sluis #44 à #51 :
  - étape 1 : identités et clés ;
  - étape 2 : machine de confiance ;
  - étape 3 : recette VPS ;
  - étape 4 : CNPG et WAL ;
  - étape 5 : backend chiffré ;
  - étape 6 : seconde production éphémère ;
  - étape 7 : barrière et preuves CyFun ;
  - étape 8 : K3s à trois nœuds.

  Le déploiement de Sluis lui-même est Sluis #114, et la PR du palier 2 est Sluis #115.
- **H0** : #57, fait le 2026-11-29 : la cause du redémarrage était la mémoire (256 Mi), la sonde de vie lit `/api/health` et le gate vérifie qu'aucun redémarrage n'a eu lieu.
- **H2** :
  - #58, réconcilier par Flux dans le gate `k8s` avec un fichier de versions unique ;
  - opérateur de secrets, descellement automatique, CNPG à trois instances.
- **H3** :
  - éclatement des zones et bascule d'un namespace d'un cluster à l'autre ;
  - ~~étendre le gate `k8s` à kit-fastapi et kit-php~~ fait au nivellement du 2026-12-22.

### C8 · Exploiter

`skills/fiabilite-sre.md`, `correctif-securite.md`, `support-trois-lignes.md`,
`deploiement-progressif.md` ; porte `exploitation` et routage des signaux (`pilote/signaux.md`).

- **État** :
  - la méthode est écrite, la porte `exploitation` est en v0 ;
  - les kits exposent `/api/health` seulement : pas de métriques, ni de gate `rolling`, ni de journal d'accès ;
  - côté Sluis, la supervision et la disponibilité relèvent du socle E (Sluis #111), et le retour arrière automatique de Sluis #5.
- **H1** :
  - #10, recaler la porte `exploitation` sur la première mise en production réelle ;
  - un objectif de service écrit par produit.
- **H2** : #60, gate `rolling`, métriques et gate `e2e-tracabilite`.
- **Réponse automatique à l'intrusion** (demande du PO du 2026-12-16 ; Sluis ADR-050 contresigné, Kongruenz axe S.4 à S.11) :
  - détection Falco et Tetragon, signatures sans ambiguïté dans une image distroless (shell, binaire écrit puis exécuté, reverse shell, sortie inattendue) ;
  - isolation réseau par Tetragon (décision du PO) : label de quarantaine, `connect` refusés, processus fautif tué ;
  - gel forensique par l'API Checkpoint du kubelet (décision du PO), sans entrer dans le conteneur : point de contrôle, pod détaché, instantanés, journaux, audit de l'API ; haché, signé, chiffré, hors grappe ;
  - runbooks générés par la CI depuis les règles, gate rouge si une règle n'a pas son runbook ;
  - porté par un skill Foyer de réponse aux incidents, que les kits et le dépôt cible reprennent ;
  - entre au palier du Kubernetes managé, après la preuve de faisabilité sur l'éphémère (eBPF, CRIU, accès au kubelet).
- **Premier retour, palier Compose (2026-12-16)** : Falco en observation et Tetragon en mode audit (action `Post` seulement, rien d'armé) tournent sur un hôte Docker de l'écosystème, chacun sous un profil AppArmor dédié plutôt que désactivé. Mesuré : pics de démarrage 592 Mo (Falco) et 273 Mo (Tetragon), 75 à 130 Mo au repos. Bruit relevé : les vérifications de santé lancent des shells en continu, et les sorties réseau légitimes (alertes, sondes) sont nombreuses ; c'est le parent du processus qui distingue le normal de l'anormal. Bilan le 2026-12-23, avant d'armer deux ou trois règles. À reprendre dans le skill de réponse aux incidents.
- **Skills à écrire, priorités du planning 2027** :
  - #118, skill correctif de sécurité automatique : **priorité 1** (décision du PO du 2026-12-16), H1, déclenché par la contresignature de Sluis ADR-051 ;
  - #119, skill journalisation et preuves, port `JournalSecurite` dans les kits : priorité 3, après le journal d'audit chaîné de Sluis.

### C9 · Cycle de vie des données

`skills/export-donnees.md`, `skills/decommissionnement.md`, portes `export` et
`decommissionnement` (`pilote/ADR-cycle-de-vie.md`).

- **État** :
  - l'effacement est prouvé dans kit-actix ;
  - l'export et le décommissionnement sont conçus (ADR-006 de kit-actix), pas codés.
- **H1** : #61, export par personne et décommissionnement dans les kits.
- **Restent [à compléter] par le PO** : les durées de conservation, les détenteurs de la clé d'archive, la notification aux autorités (chaîne technique : C10, signalement préparé ; un humain qualifie et envoie en un clic, décision du 2026-12-16, #99).

### C10 · Conformité

`skills/conformite.md` : CyFun 2025 Essential par défaut, les gates comme producteurs de preuves,
l'autoévaluation en gate review. Cibles régulées : FAPI 2.0, SecNumCloud, HDS (ADR-003 de
kit-actix).

- **État** :
  - la méthode est écrite et appliquée ;
  - le palier régulé est conçu, avec des choix ouverts : prestataire qualifié, DPoP ou mTLS, coût du PASSI et d'EBIOS RM ;
  - côté Sluis : socle sécurité A à F (Sluis #107 à #112, PR #106) et épopée CyFun (Sluis #10, étape 7).
- **H1** : la première autoévaluation CyFun d'un produit en service.
- **H3** : le palier régulé, s'il est déclenché par un client qui l'exige.
- **Diligence maximale générée** (demande du PO du 2026-12-16) :
  - un dossier régénéré à chaque version : chaque mesure du référentiel retenu reliée à ses preuves (ADR, gates, journaux, exercices, gels) ; un gate rougit sur une mesure sans preuve ;
  - pour chaque incident, un dossier post-mortem généré depuis l'archive de gel, lisible par une autorité de contrôle, un assureur ou un client ;
  - signalement préparé : échéances NIS2 (24 h, 72 h, un mois), RGPD (72 h) et assureur qui démarrent seules, formulaires préremplis, relances ;
  - décisions du PO du 2026-12-16 (#99) : un humain qualifie et envoie le signalement en un clic ; SPIFFE/SPIRE reste écarté (Sluis ADR-042), réexaminé quand Keycloak le sort de preview ; référentiels : CyFun 2025, ISO 27001 A.5.24 à A.5.28, NIS2 art. 21 et 23, RGPD art. 32 à 34, clauses de l'assureur ;
  - reste à fournir par le PO : le contrat ou l'offre d'assurance cyber (délais et canal de notification).

### C11 · Retoucher l'UX

`skills/retouche-ux.md` (décision `skills/ADR-retouche-ux.md`, amendée le 2026-11-29) : une fois
le domaine posé par BMAD, une **maquette cliquable** (phase M) montre l'îlot sur le contrat simulé,
avant le back ; quand l'UI gêne l'utilisateur, l'atelier du kit la retouche (phase U) dans le
périmètre de l'îlot ; un changement de
contrat ou de domaine est arbitré et repart en conception. Pas de vibe coding en amont : une
exploration faite ailleurs entre par le rétrofit. Phase U des parcours `nouveau` et `release`.

- **État** :
  - kit-actix : l'atelier n'avait jamais démarré (front vers un dossier absent, lanceur absent,
    aucune consigne chargée par l'agent). Réparé sur `dev` le 2026-11-29 : îlot servi par Vite en
    rechargement à chaud, back sous `cargo watch`, voyant d'architecture (`verify.sh` à chaque
    sauvegarde), bandeau « retouche UX », formats mobile, tablette et bureau, `atelier/lancer.sh` (#73).
  - Gate `atelier` (`harness/e2e-atelier.sh`, #62) **vert le 2026-11-29** sur une copie jetable :
    terminal à identifiants, socket Docker en lecture seule, `/api` par Vite, rechargement du front
    et du back, voyant rouge sur une dépendance interdite puis vert.
  - L'architecture est **gardée par trois verrous**, prouvés par le gate `atelier` : le voyant
    rejoue `verify` et le nouveau gate `architecture` (sens des dépendances entre couches, un test
    par cas d'usage, cliquet sur 11 écarts hérités de la couche HTTP) ; l'agent ne termine pas son
    tour en rouge (hook `Stop`) ; rien ne se committe en rouge (hook `pre-commit`).
  - Hors garantie, nommé : la qualité du modèle métier (un domaine pur mais mal découpé passe les
    règles) ; l'équivalent du hook `Stop` pour OpenCode ; les écarts hérités de la couche HTTP, à
    résorber (composition hors de `http/`).
  - **Réseau sortant de l'agent borné** (#74), prouvé par le gate `atelier` des trois kits le
    2026-11-30 : l'agent n'est que sur des réseaux internes ; sa seule sortie est un mandataire à
    liste blanche (`atelier/sortant/` : fournisseur du modèle, connexion, registre npm, HTTPS
    sur 443). Domaine hors liste et imitation par suffixe refusés (403), aucune route directe.
    Non prouvé : le passage du harnais réel à travers le filtre, qui demande un vrai jeton ; à
    jouer par un humain.
  - Correctif du même jour : ttyd écrivait les identifiants du terminal dans son journal, visible
    dans la vue « journaux » ; `-d 3` dans les trois ateliers et l'instance du cockpit, vérifié
    par leurs gates.
  - Non prouvé : l'agent lui-même (aucun jeton de modèle dans un gate).
  - Méthode écrite le 2026-11-29 : skill `retouche-ux`, ADR, phase U, routage de la doléance
    d'ergonomie dans `pilote/signaux.md` (#77). Reste : les decks pour les associés.
  - Le **périmètre de la retouche est tenu**, prouvé par le gate `atelier` le 2026-11-29 :
    `harness/perimetre.sh` compare le contrat, le domaine, l'application et les migrations à leur
    empreinte d'entrée en session ; le voyant passe à « arbitrage », la fin de tour et le commit de
    ces fichiers sont refusés depuis l'atelier (`FOYER_ATELIER=1`) ; modèle de demande de
    changement de domaine dans `docs/demandes-domaine/`. Non prouvé par le gate : la lecture seule
    de l'empreinte pour l'agent (déclarée dans la composition).
  - La **maquette cliquable** (`bash atelier/lancer.sh --maquette`), prouvée par le gate
    `maquette` le 2026-11-29 : ni base ni back, l'îlot par Vite sur l'API simulée depuis le contrat
    (Prism, réponses tirées des exemples du contrat), 404 hors contrat, session fictive, voyant en
    arbitrage si le contrat change. Sans état, par construction.
  - **kit-fastapi** : atelier de retouche UX prouvé par son gate `atelier` le 2026-11-30 (#75) :
    îlot par Vite, back sous `uvicorn --reload`, base à lui, inscription, connexion et tâche par le
    relais de Vite ; voyant sur `verify` et un gate `architecture` en Python standard (sens des
    couches, un test par cas d'usage, cliquet sur 12 écarts hérités : la composition dans
    `app/http/`, `GetAccount` sans test) ; périmètre, sur le chemin réel du contrat (un schéma
    changé sans contrat régénéré est rouge, le contrat régénéré est un arbitrage) ; hook `Stop`
    prouvé dans le conteneur de l'agent, qui a le Python du kit ; hook `pre-commit`. Sans maquette
    cliquable ni panneau du pilote (UI Foyer), à reprendre de kit-actix.
  - **kit-php** : atelier de retouche UX prouvé par son gate `atelier` le 2026-11-30 (#76) : îlot
    par Vite, back par le serveur intégré de PHP (même contrôleur frontal que chez l'hébergeur, API
    Platform), dont le conteneur compilé de Symfony est vidé à chaque sauvegarde dans `src/`,
    session conservée ; base MySQL à lui, login sans privilège ; voyant sur `verify` et un gate
    `architecture` en PHP seul (cliquet sur 6 écarts hérités : la couche HTTP reçoit la racine de
    composition) ; périmètre (le contrat, écrit à la main dans ce kit, touché = arbitrage) ; hooks
    `Stop` (dans l'agent, qui a PHP) et `pre-commit`. Sans maquette cliquable ni panneau du pilote.
- **Priorité** : les decks (#77) ; puis la maquette cliquable et le panneau du pilote dans
  kit-fastapi et kit-php (#82).

### C12 · Piloter et cockpit

Le pilote (`pilote/`) : six portes, un registre partagé, l'arbitrage des points irréversibles, un
sous-agent par rôle, et le persona et le skill choisis par le signal. L'UI Foyer et le cockpit
sont conçus dans les ADR-005 et 007 de kit-actix.

- **État** :
  - le pilote est prouvé sur des projets réels ;
  - l'arbitre de promotion reste **provisoire** (#7) ;
  - **UI Foyer v0** dans l'atelier de kit-actix, prouvée par le gate `ui-foyer` le 2026-11-29 (#78) :
    journal d'événements `.foyer/evenements.jsonl` à liste fermée, sans texte libre, écrit par les
    hooks de Claude Code, les gates de la CI et l'agent ; validé par le service `garde` ; panneau du
    pilote (registre, rôle, skills, gates, arbitrages) et boutons qui écrivent les commandes Foyer
    dans le terminal, vérifiés dans Chromium ; cœur Foyer monté en lecture seule, commandes et
    sous-agents du projet en pointeurs. Non prouvé : les champs des hooks sur un vrai tour de
    Claude Code. Écart nommé avec l'ADR-005 : ni Traefik, ni back FastAPI, ni SSE dans la v0 ;
  - **cockpit v0** dans `pilote/ui/cockpit/`, prouvé par ses gates le 2026-11-29 (#79), sur un poste :
    un signal signé ou une sonde relevée instancie le pilote sous le persona et les skills de la
    table de `pilote/signaux.md` (type et rang lus dans le cœur, jamais recopiés), rattaché à la
    personne de garde ; une instance par produit, file rangée par la règle 4 ; liste des instances
    et bascule d'un clic vérifiées dans Chromium ; un lanceur qui démarre et arrête des agents
    déclarés d'avance, sans pouvoir en créer. Non prouvé : un vrai tour de modèle. Écarts nommés :
    un seul membre, page sans authentification sur 127.0.0.1, ni coopérative, ni SSE, ni fin
    automatique d'une instance. **Portefeuille** : le collecteur lit le bloc « En-tête machine » du
    registre de chaque produit (`pilote/state.template.md`), en lecture seule et en valeurs de forme
    fermée, et lève les alertes de l'ADR-007 (porte bloquée, version précédente absente, sonde,
    budget d'erreur, échéances de correctif, d'export et de destruction, couverture des astreintes) ;
    gates `cockpit-portefeuille` et `cockpit-couverture`. Sans source au registre : coût et capacité,
    priorisation WSJF ;
  - l'évolution des kits est **écrite** (`pilote/ADR-evolution-des-kits.md`, accepté le 2026-11-30) : origine au
    registre, socle et journal des évolutions par kit. Le socle est **vérifié** depuis le 2026-11-30
    (règle K1 du gate `verify` des trois kits, sur `socle.sha256`). La reprise est écrite le même
    jour : phase K de la porte `release`, `pilote/kit-depuis.sh` qui mesure l'écart depuis
    l'origine, signaux `correctif-kit` (E1bis) et `evolution-kit` (phase K), bloc « Reprises du
    kit » au registre. Le portefeuille du cockpit compte ce que chaque produit n'a pas repris de
    son kit, et lève l'alerte `correctif-kit` pour un correctif de sécurité non repris. Pas encore
    rejouée sur un projet dérivé réel ; le cockpit alerte, il n'instancie pas encore de pilote sur
    ce signal (#70, #83).
  - **ta console et l'accès à distance** le 2026-11-30 (#88) : ttyd sur tmux dans le cockpit, dépôts
    montés, ni socket Docker ni dossier personnel ; accès par Tailscale `serve`, aucun port ouvert.
    Prouvé par le gate `cockpit-console`, et l'accès HTTPS réel constaté par le PO le 2026-11-30.
- **Décisions** : les ADR-005 (UI Foyer) et 007 (cockpit) de kit-actix sont acceptés le 2026-11-29 ;
  l'ADR-007 est amendé le 2026-11-30 (accès par réseau privé).
- **Priorité** : le reste de l'ADR-005 (Traefik et authentification commune, SSE), puis le portefeuille
  du cockpit (collecteur des registres) ; #79 reste ouverte pour eux.
- **H1** :
  - #7, relever les métriques de l'arbitre de promotion ;
  - #70 : rejouer la phase K sur un projet dérivé réel, et que le cockpit émette `correctif-kit` et
    `evolution-kit` de lui-même pour chaque produit de son portefeuille ;
  - l'UI Foyer exposée sur internet, derrière le second facteur (dépend de C4).
- **H3** : le cockpit multi-instances et la coopérative ; la facturation et la gouvernance restent [à compléter].

### C13 · Agents et workflows

Des agents et des workflows **dans les solutions générées**, exposés par des serveurs MCP.
Décision du PO du 2026-11-29 : une **bibliothèque native par kit** :

- Python LangChain et LangGraph pour kit-fastapi ;
- `rmcp` et `rig` pour kit-actix ;
- `mcp/sdk` et LLPhant pour kit-php.

- **Principes** :
  - l'agent est un adaptateur : il passe par les ports, jamais par la base ;
  - la règle de séparation de `skills/enforcement.md` s'applique ;
  - le gate d'évaluation tourne en CI sur un **modèle simulé**.
- **H1** (épopée #63), dans cet ordre :
  1. #64, l'ADR et le skill ;
  2. #65, kit-fastapi : serveur MCP des todos, agent LangGraph, gate `agents` ;
  3. #66, kit-actix et kit-php.
- **Écrit le 2026-11-29** (#64) : `skills/agents-workflows.md` et `skills/ADR-agents-workflows.md`
  (proposé). L'agent est un adaptateur d'entrée ; MCP est le contrat exposé, cloisonné par le jeton
  de la personne ; le modèle est un port ; aucun geste irréversible n'est donné au modèle ; le gate
  `agents` tourne sur modèle simulé ; le premier envoi de données réelles à un fournisseur est un
  point d'arbitrage (`pilote/arbitrage.md`).
- **Partiel dans kit-fastapi le 2026-11-29** (#65, `kit-fastapi/docs/adr/ADR-002-agents-mcp.md`, accepté le 2026-11-30) :
  - serveur MCP (SDK officiel) ouvert par le jeton porteur de la personne, outils = cas d'usage ;
  - workflow LangGraph borné, au-dessus de ce serveur ;
  - gate `agents` sur modèle simulé, conteneur sans réseau : dix scénarios verts, dont le cloisonnement entre deux personnes et le texte piégé ;
  - verrou de dépendances séparé : rien de neuf ne part chez l'hébergeur ;
  - licences relevées : MIT pour `mcp`, LangGraph et `langchain-core`, transitives permissives.
- **Reste pour kit-fastapi** : transport HTTP « streamable » derrière l'authentification de l'API, adaptateur d'un fournisseur réel (après arbitrage), interface de confirmation d'une proposition.
- **Avant adoption dans kit-actix** : vérifier la licence de `rig` dans son dépôt (#66).

### C14 · Supports pédagogiques

30 decks sourcés dans `decks/`, rendus sans CDN (`scripts/gen_decks.py`). Les vidéos, podcasts et
infographies sont archivés dans `archives/`.

- **Suite** : un deck par capacité nouvelle, toujours tiré d'une source du dépôt. Le deck des agents est le 29 (#64).

---

*Tenue par l'Architecte Solution. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
