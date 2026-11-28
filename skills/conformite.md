# Skill — Conformité réglementaire

*Skill **transversal** enfant de la primitive `../Boucle-de-retroaction.md`. L'outil qui **objective** ici n'est ni un test ni un état, mais la **correspondance entre un mécanisme Foyer et un contrôle exigé par un standard**. Il s'appuie sur `gates.md` (où les contrôles s'exécutent) et `enforcement.md` (où ils contraignent vraiment).*

> **Registre.** Ce skill **cartographie** (guidance) : il montre quels mécanismes Foyer répondent à quelles exigences, et **où les angles morts demeurent**. Il ne **certifie** rien et ne remplace ni une évaluation de conformité, ni un système de management documenté (ISO 42001 / 27001). Foyer fournit la **couche des contrôles** — pas le tampon. *« Assez conforme pour qu'on cesse de vérifier »* est le danger surveillé.

---

## 1. Principe — conforme par construction, pas par déclaration

Foyer n'est pas un cadre de conformité, c'est une **pratique d'ingénierie**. Mais le cœur que les standards exigent — **supervision humaine, secure-SDLC, traçabilité, enforcement architectural** — est précisément ce que la méthode opérationnalise au grain du craft quotidien. La conformité n'est donc pas un livrable ajouté à la fin : elle **tombe** des mécanismes déjà en place. Ce skill rend cette correspondance explicite et auditable.

## 2. Les trois cercles → mécanisme Foyer

### Mondial (standards volontaires, certifiables)

| Exigence | Mécanisme Foyer |
|---|---|
| **ISO/IEC 42001** (AIMS) · **NIST AI RMF** *Govern* — responsabilité, gouvernance IA | Le **répondre-de** (`../Manifeste-Foyer.md` §5), « génère / l'humain valide », ADR/RFC comme traces de gouvernance |
| **ISO/IEC 27001:2022** (SMSI, Annexe A) — accès, dépendances, secrets | **Security gate** : SAST, SCA, secrets, licences (`gates.md`) |
| **NIST SSDF** (SP 800-218) — secure-SDLC | Boucle de craft `cycle-dev.md` + gates en local **et** en CI (DRY) |
| **OWASP Top 10 LLM** — *excessive agency* (#6), supply chain (#3) | Anneau 1 permissions `deny`/`ask` + sandbox (`enforcement.md`) ; SCA/licences |
| **SLSA / SBOM** — provenance de la chaîne de build | **SBOM** ✓ au plancher de `gates.md` (CycloneDX, `../tools/gates/`) ; **provenance SLSA** ⚠️ **angle mort** — voir §5 |

### Européen (droit contraignant)

| Texte | Exigence clé | Mécanisme Foyer |
|---|---|---|
| **EU AI Act** (Rgt 2024/1689) | Supervision humaine (Art. 14), journalisation (Art. 12) | **Répondre-de** + registre **TRACE** (`enforcement.md`, `tool.execute.after`) |
| **NIS2** (Dir. 2022/2555) | Gestion des risques cyber, responsabilité direction | Security gate + 3 anneaux d'enforcement ; gate review par jalon |
| **Cyber Resilience Act** | *Security-by-design*, SBOM, gestion des vulnérabilités | Distroless (`convergence-iac.md`), SCA ✓, **SBOM** ✓ au plancher de `gates.md` ; **provenance + reporting** ⚠️ §5 |
| **RGPD** | Art. 22 — pas de décision *entièrement* automatisée | Le répondre-de **est** l'intervention humaine garantie |
| **DORA** | Résilience opérationnelle (finance) | Rollback, restauration testée (`convergence-iac.md`) |

### Belge (transposition)

| Référentiel | Mécanisme Foyer |
|---|---|
| **Loi NIS2 du 26 avril 2024** + AR · autorité **CCB** / CSIRT | Mesures de gestion des risques objectivées par la security gate ; **reporting d'incident** ⚠️ §5 |
| **CyberFundamentals (CyFun®) 2025** — construit sur le **NIST CSF 2.0**, niveaux cumulatifs Small/Basic/Important/Essential ; coexiste avec CyFun 2023 jusqu'au 18 avril 2027 | L'ancrage ISO 27001 de `gates.md` couvre l'ossature ; le niveau CyFun visé (défaut : §2bis) fixe le **seuil de l'exigence de jalon** |
| **APD / GBA** (RGPD) | cf. RGPD ci-dessus |

## 2bis. Niveau CyFun visé — partir de la menace

**Défaut : Essential** pour tout produit qui conserve des données de ses utilisateurs (`../pilote/defaults.md`). Ce n'est pas une obligation réglementaire : un porteur seul n'est en général pas soumis à NIS2. C'est un choix **par la menace**. Les attaques réalistes contre un produit riche en données (vol d'identifiants, abus de privilèges, rançongiciel, exfiltration, faille applicative) appellent des mesures qui n'existent qu'aux niveaux Important et Essential. S'arrêter à Basic, c'est se protéger de l'attaque opportuniste, pas de celle qui vise les données.

**Volume.** Le modèle est cumulatif : pour Essential, il faut satisfaire environ 230 exigences, dont 29 *key measures* (13 Basic, 9 Important, 7 Essential). Le seuil de maturité est de 3/5 pour chaque *key measure* et chaque catégorie, et de 2,5/5 au global.

**Trois couches, chacune portée une fois et héritée par chaque projet :**

| Couche | Porteur | Contenu |
|---|---|---|
| **Plateforme** | le déployeur (Sluis) | Sauvegardes immuables et testées, journaux hors hôte, séparation production / test, pare-feu, accès à privilèges |
| **Application** | **Foyer** (ce skill, `gates.md`, livrables BMAD) | Voir la table ci-dessous |
| **Organisation** | documents du porteur | Politiques, analyse de risque, plan de réponse aux incidents, fournisseurs, formation |

**Couche application — ce que Foyer doit garantir dans le produit.** ★ = *key measure*, B / I / E = niveau.

| Menace | Exigences CyFun 2025 | Mécanisme Foyer attendu |
|---|---|---|
| Vol d'identifiants | PR.AA-03.2 ★B, PR.AA-01.4 E, PR.AA-02.2 E | MFA dans l'application, identifiant unique par utilisateur et par processus |
| Abus de droits dans le produit | PR.AA-05.3 ★B, PR.AA-05.6 I | Moindre privilège dans le modèle d'autorisation, séparation des rôles métier |
| Faille applicative | ID.RA-08.1 ★I, PR.PS-06.3 E, ID.IM-03.9 E | Plan de gestion des vulnérabilités (dépendances, divulgation coordonnée : `../bmad/livrables/plan-vulnerabilites.template.md`), secure-SDLC (`cycle-dev.md` + `gates.md`), tests spécialisés |
| Exfiltration | ID.AM-03.3 ★E, PR.DS-02.2 E | Flux de données cartographiés dans le livrable Architecture (section *Données et flux* de `../bmad/livrables/architecture.template.md`), chiffrement en transit |
| Données au repos | PR.DS-01.x, GV.PO-01.2 I | Politique de chiffrement applicatif (secrets, champs sensibles) |

Les identifiants sont cités **sans le texte du CCB**, qui diffuse ses documents sous TLP:GREEN. Le texte des exigences se lit dans les livrets officiels (`cyfun.eu`).

**Ce que le niveau ne garantit pas.** Un mapping n'est pas une conformité (§4) : seule une autoévaluation documentée, avec une preuve par réponse, permet de dire « aligné », et seule une évaluation par un organisme accrédité permet de dire « conforme ». Pour un porteur seul, certaines exigences ne passent que par des mesures compensatoires ou des tiers. Elles se **nomment**, elles ne se taisent pas :

| Exigence | Pourquoi un porteur seul ne la tient pas | Mesure compensatoire documentée |
|---|---|---|
| Séparation des tâches (PR.AA-05.6 I) | La même personne écrit, valide et déploie | Les points irréversibles passent par l'anneau 3 (`enforcement.md`) : protection de branche, CI qui rejoue tout, journaux hors hôte que le porteur ne peut pas réécrire (couche plateforme). La machine tient le rôle du second, l'autoévaluation le dit |
| Évaluation indépendante (ID.IM-03.7 E) | Personne d'autre n'évalue | Relecture des notes des *key measures* par un pair à chaque autoévaluation (§2quater) ; évaluation par un tiers dès qu'un produit est mis sur le marché dans le cadre d'une activité commerciale (§3) |
| Audit des fournisseurs (GV.SC-07.3 E) | Un porteur seul n'audite pas un hébergeur ou une forge | Les attestations publiées par le fournisseur (certification, rapport d'audit), relues à chaque gate review, remplacent l'audit qu'on ne peut pas mener sans l'égaler ; un plan de sortie par fournisseur critique (test de réversibilité, `arbitrage-hybride.md` §3) borne le risque qui reste |

Une mesure compensatoire n'efface pas l'écart : dans l'autoévaluation, la note reflète ce qui est réellement en place, et le commentaire nomme la compensation.

## 2ter. Les gates comme producteurs de preuves

Le seuil de maturité 3/5 demande qu'une activité soit **appliquée et documentée**, avec une preuve par réponse de l'autoévaluation. Les gates de `gates.md` produisent déjà ces preuves à chaque build. Il manquait de dire à quelle exigence chacune répond.

| Rapport produit | Gate · registre | Format | Preuve pour |
|---|---|---|---|
| Nomenclature des dépendances | SBOM · plancher | CycloneDX | ID.AM-02.1 B, ID.AM-02.2 I (inventaire logiciel tenu à jour) |
| Scan de l'image | vulnérabilités conteneur · plancher | SARIF | ID.RA-01.1 B, ID.RA-01.2 I, ID.RA-01.6 I (vulnérabilités identifiées) |
| Analyse des dépendances | SCA · jalon | JSON de l'outil | ID.RA-01.1 B, ID.RA-01.6 I |
| Montées de version fusionnées après un avis | SCA · jalon (la PR, pas le rapport) | historique Git | ID.AM-08.2 ★B, PR.PS-02.1 I (correctifs installés, logiciel maintenu selon le risque) |
| Détection de secrets | secrets · plancher | SARIF | PR.AA-01.1 ★B (moyens d'authentification des services gérés, jamais dans le code) |
| Analyse statique | SAST · jalon | SARIF | PR.PS-06.1 I, PR.PS-06.3 E (sécurité intégrée au cycle de développement) |
| Gates verts avant fusion | chaîne complète | journal de CI | PR.PS-06.2 I (changements testés avant la production) |

**Trois règles pour qu'un rapport compte comme preuve.**

1. **Rattaché.** Un rapport nomme le commit, la date et la version de l'outil qui l'a produit. Sans ces trois éléments, il prouve qu'un outil a tourné un jour, pas que *ce* logiciel a été vérifié.
2. **Conservé au-delà de la CI.** Les artefacts de CI expirent (90 jours dans les gabarits de `../tools/gates/`), et une gate review peut venir plus tard. À chaque gate review, et à chaque version publiée pour le SBOM, les rapports sont **archivés** avec la version (pièces jointes de la release, ou dossier de preuves versionné) sous un manifeste : commit, date, outil et version, identifiants CyFun couverts.
3. **Un rapport rouge trié est aussi une preuve.** ID.RA-01 demande des vulnérabilités « identifiées, validées et enregistrées » : le finding plus sa décision de triage (issue, ADR, correctif) prouve davantage qu'un rapport vert, qui ne montre que l'absence de résultat d'un outil.

**Ce que les rapports ne prouvent pas.** Le **plan** de gestion des vulnérabilités (ID.RA-08.1 ★I) est un document, pas un rapport : ses scans n'en sont que l'exécution (gabarit : `../bmad/livrables/plan-vulnerabilites.template.md`). Ni l'identification des menaces sur l'architecture (ID.RA-01.1 couvre aussi l'architecture réseau et système, que les scans de code ne voient pas), ni les tests de sécurité spécialisés (ID.IM-03.9 E). Une preuve partielle se déclare partielle dans l'autoévaluation.

## 2quater. L'autoévaluation en gate review

Le mapping (§2bis) et les preuves (§2ter) ne disent pas où l'on en est. C'est le rôle de l'**outil d'autoévaluation du CCB**, celui du niveau visé, rempli en **gate review** (`../Methode-Foyer.md` §3).

**Quand.** *Défaut annoncé :* complète à la première gate review qui suit le choix du niveau, puis à chaque version publiée et au moins une fois par an. Entre deux, chaque gate review ne revoit que les *key measures* et les catégories sous le seuil.

**Comment noter.** L'outil note chaque exigence sur deux axes, la maturité de la **documentation** et celle de la **mise en œuvre**. Les livrables Foyer (Architecture, plan de gestion des vulnérabilités, ADR) nourrissent la première ; les rapports archivés (§2ter) nourrissent la seconde. Chaque réponse porte dans sa colonne de commentaire **le lien vers sa preuve** ; une note sans preuve se justifie dans le commentaire, ou elle baisse.

**Le verdict** reprend les seuils de §2bis : chaque *key measure* et chaque catégorie à 3 au moins, le total à 2,5 au moins. Il entre dans le compte rendu de la gate review : seuils atteints ou non, et nombre d'écarts.

**Chaque écart devient une story,** rattachée à sa couche : plateforme (backlog du déployeur), application (backlog du produit), organisation (documents du porteur). Les *key measures* passent en premier. Un écart accepté sans story se trace en ADR, avec une date de réexamen.

**Où vit le fichier rempli : jamais dans un dépôt public.** L'outil reprend le texte du CCB (TLP:GREEN), et une autoévaluation remplie est une carte des faiblesses du produit. Elle reste dans l'espace privé du porteur. Le dépôt public ne reçoit que le verdict et les stories, rédigées comme des capacités à construire et non comme des failles à exploiter. Une vulnérabilité exploitable suit le plan de gestion des vulnérabilités, pas le backlog public.

## 2quinquies. Cibles sectorielles : FAPI 2.0, SecNumCloud, HDS

CyFun fixe le **plancher commun**. Certains produits ont en plus une **cible sectorielle**, imposée par leurs données ou par leur client. Trois reviennent souvent. Elles ne pèsent pas sur la même couche (§2bis), et c'est la première chose à dire :

| Cible | Ce que c'est | Couche qui la porte | Quand elle s'applique |
|---|---|---|---|
| **FAPI 2.0** (OpenID Foundation) | Un profil de sécurité d'OAuth 2.0 pour les API à haute valeur : finance ouverte, santé, données sensibles | **Application** : le serveur d'autorisation et l'API du produit | Le produit expose ou consomme une API qui donne accès à de l'argent ou à des données sensibles, ou le client l'exige |
| **SecNumCloud** (ANSSI, France) | Une **qualification** de prestataire de cloud : sécurité, et protection contre les lois extra-européennes | **Plateforme** : l'hébergeur, jamais le produit seul | Données sensibles d'une administration française, ou client qui l'exige par contrat `[caler]` sur la doctrine en vigueur |
| **HDS** (France) | Une **certification** obligatoire pour héberger des données de santé à caractère personnel pour le compte d'un tiers | **Plateforme**, et le contrat avec l'hébergeur | Le produit conserve des données de santé de patients en France |

Le cadre est belge (CyFun, CCB), mais SecNumCloud et HDS sont **français** : ils s'appliquent dès que le produit sert un client ou des patients en France. Le veilleur réglementaire les inscrit à la fiche de conformité, ou écrit pourquoi ils ne s'appliquent pas.

### FAPI 2.0 — ce que le profil exige

Version **finale** approuvée par l'OpenID Foundation le 22 février 2025, après une analyse formelle de sécurité. Les exigences structurantes du *Security Profile* :

- **PAR** (*Pushed Authorization Requests*) : la requête d'autorisation part du serveur du client, jamais par le navigateur ;
- **PKCE** obligatoire ;
- **jetons liés à l'émetteur** (*sender-constrained*) : **mTLS** (RFC 8705) ou **DPoP** (RFC 9449). Un jeton volé ne sert à rien sans la clé ;
- **authentification du client** par **mTLS** ou **`private_key_jwt`**, jamais par secret partagé ;
- pas de redirection ouverte.

Un second profil, *Message Signing*, ajoute la signature des requêtes et des réponses quand la **non-répudiation** est exigée.

**Comment Foyer l'objective.** FAPI se décide en phase A : l'Architecte l'inscrit dans le livrable Architecture (couche contrat), avec un ADR. Ensuite, c'est du code, donc du `cycle-dev` :

- chaque exigence du profil devient un test **`@security`** (requête sans PAR refusée, jeton rejoué sans la clé refusé, client sans `private_key_jwt` refusé) ;
- la **suite de conformité** publiée par l'OpenID Foundation joue le rôle d'outil externe `[caler]` sur son branchement en gate : un gate `conformite-fapi`, à code de sortie, au jalon ;
- on **n'écrit pas** son serveur d'autorisation : on en choisit un dont la conformité FAPI 2.0 est attestée, et l'on teste son intégration. C'est une dépendance **assumée**, à tracer.

### SecNumCloud — une qualification de l'hébergeur

Référentiel de l'ANSSI, **version 3.2 du 8 mars 2022**. Au-delà des exigences de sécurité (proches d'ISO 27001), il ajoute la **protection contre le droit extra-européen** : siège dans l'Union européenne, et des plafonds sur le capital et les droits de vote détenus hors de l'Union (24 % par une seule entité, 39 % au total).

**Ce que Foyer en tire.** Un produit **n'est pas** « SecNumCloud » : seule une offre d'hébergement est qualifiée. Foyer ne peut que :

- **choisir** une offre qualifiée, et le vérifier sur la liste publiée par l'ANSSI, pas sur la plaquette du fournisseur ;
- **ne pas en sortir** : une sauvegarde, un journal ou un service tiers hors de l'offre qualifiée (forge, supervision, LLM) rompt la promesse. Les flux de la section *Données et flux* du livrable Architecture le montrent ;
- garder la distinction du Manifeste : **résider n'est pas être souverain**. Un hébergement en France sur une offre non qualifiée n'est pas SecNumCloud.

Un hébergement infogéré ou un déployeur qui n'est pas qualifié **ne répond pas** à cette cible. Si elle s'applique, c'est un **point irréversible** : arbitrage 🔴 sur la modalité (quelle offre qualifiée), avant toute donnée réelle.

### HDS — une certification de l'hébergeur de santé

Obligatoire en France pour héberger des données de santé à caractère personnel pour le compte d'un tiers (Code de la santé publique, article L.1111-8). Le **référentiel 2.0** est fixé par l'arrêté du 26 avril 2024 (Journal officiel du 16 mai 2024). Ce qui compte pour un produit :

- la certification HDS s'appuie sur une **ISO/IEC 27001:2022** de l'hébergeur ;
- les données de santé sont **stockées dans l'Espace économique européen**, y compris chez les sous-traitants de l'hébergeur ;
- la période de transition est **close depuis le 16 mai 2026** : un certificat valide atteste du référentiel 2.0. Une version 2.1 est en préparation `[caler]` à sa publication.

**Ce que Foyer en tire.** La règle est déjà écrite pour l'hébergement infogéré : **sans certification HDS relevée, jamais de donnée de santé** (`deploiement-heberge-infogere.md`, rôle `deployeur-heberge`). Elle vaut partout :

- le **DPO** qualifie la donnée dès la phase A (section *Données et flux*) : une donnée de santé fait de HDS une cible, pas une option ;
- l'hébergeur **et chacun de ses sous-traitants** qui touchent la donnée sont certifiés sur le bon périmètre `[caler]` sur les activités couvertes par le certificat ;
- la **preuve** est le certificat en cours de validité, relu à chaque gate review, comme les autres attestations de fournisseur (§2bis) ;
- passer à des données de santé réelles est un **point irréversible** : arbitrage 🔴.

### Ce que ces cibles ne changent pas

Elles **s'ajoutent** au plancher et au niveau CyFun, elles ne les remplacent pas. Une offre SecNumCloud ou HDS ne rend pas le code du produit sûr ; un serveur d'autorisation FAPI ne protège pas une API dont le modèle d'autorisation est faux. Chaque cible se **nomme** à la fiche de conformité, avec sa couche et sa preuve, et ses écarts deviennent des stories (§2quater).

## 3. Positionnement open-source (CRA)

Foyer dérive du Manifeste Maury (**CC BY-SA 4.0**) et n'est pas monétisé. Sous le **Cyber Resilience Act**, un tel logiciel relève vraisemblablement de l'**exemption** (OSS non commercial) ou du régime allégé **« open-source software steward »** — sans amendes administratives. *À confirmer projet par projet* : dès qu'un dérivé est **mis sur le marché dans le cadre d'une activité commerciale**, il bascule dans le champ plein du CRA (obligations §5 incluses). C'est un **point de bascule** au sens du répondre-de : à tracer explicitement.

## 4. Le registre, miroir des standards

Foyer distingue **guidance** (oriente) et **enforcement** (contraint) — exactement la distinction des standards entre **volontaire** (ISO, NIST, OWASP) et **contraignant** (AI Act, NIS2, CRA). La méthode l'assume au lieu de la confondre : un beau mapping de conformité **n'est pas** la conformité ; seul l'enforcement substrat (CI, protection de branche, sandbox — `enforcement.md` anneau 3) en **répond**.

## 5. Backlog des angles morts (stories habilitantes)

Trois écarts connus, à traiter comme des stories — pas à masquer :

1. **Provenance (SLSA)** — *angle mort réduit, pas fermé.* Le **SBOM est couvert** : il est passé au **plancher mécanique** de `gates.md` (génération CycloneDX bloquante à chaque build, implémentation dans `../tools/gates/`, choix d'outils justifié dans `../tools/gates/ADR-outillage.md`). Reste découverte l'**attestation de provenance** de la chaîne de build, elle aussi exigible sous CRA (obligations pleines déc. 2027). → *Story : attestation de provenance à la release.*
2. **Reporting d'incident / vulnérabilité** — l'obligation CRA (notification ENISA/CSIRT **sous 24 h**, dès sept. 2026) et NIS2 n'a **aucun mécanisme** dans Foyer. Terrain naturel : la production (`convergence-iac.md`, trigger AlertManager → platform engineer). → *Procédure de notification déclenchée par alerte.* **Réduit, pas fermé** : la vulnérabilité exploitée a désormais un porteur, le mainteneur sécurité (`correctif-securite.md`), qui prépare le dossier et pose la décision de notifier à l'humain ; l'incident d'exploitation a le gestionnaire d'incidents (`fiabilite-sre.md`). Il manque encore la procédure elle-même : destinataires, délais vérifiés, gabarit.
3. **Injection de prompt (OWASP LLM #1)** — les anneaux limitent l'*agency* de l'agent, pas l'injection via contenu. Deux terrains :
   - **le pilote lui-même**, qui lit issues, revues, journaux de CI et alertes écrits par des tiers. *Angle mort réduit* : la règle « ce qui a des droits ne lit pas de texte libre, ce qui lit du texte libre n'a aucun droit » est posée dans `enforcement.md` §Le contenu externe, avec sa limite pour un agent de développement interactif ;
   - **le produit livré**, s'il embarque un LLM. → *Check dédié à `gates.md` pour l'archétype concerné.*

Tant qu'un écart n'est pas comblé, on le **nomme** — un angle mort tu, c'est *« assez fiable pour qu'on cesse de vérifier »*.

## 6. Coût

**Peu de tokens, wall-clock modéré** : la conformité s'objective par revue et exécution de gates, pas par génération. Le poste dominant reste le superviseur (qui *répond de* la correspondance). Le mapping se tient idéalement **en binôme** : la transmissibilité de la conformité est elle-même un anti-*bus factor 1* (cf. Manifeste, conviction 8).

---

*Registre guidance ; le blocage (gate, CI, protection de branche) est l'enforcement. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
