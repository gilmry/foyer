# ADR — Outillage DevSecOps : la liste consolidée

*Décision d'outillage tenue au grain méthode. Applique la hiérarchie de veto de `../../skills/arbitrage-hybride.md` §5 au terrain DevSecOps. Le registre (ce qui bloque vs ce qui remonte au jugement) est fixé par `../../skills/gates.md`.*

**Statut** — retenu, sauf l'agrégateur (§5, atelier dédié à tenir). L'extension « Contrôles approfondis » du 2026-12-02 est **proposée** : elle attend la décision du PO.

---

## Contexte

Un projet qui met en place ses gates fait, sans toujours s'en rendre compte, une trentaine de choix d'outils. Chacun engage une licence, une gouvernance, une dépendance réseau, parfois un compte chez un tiers. Pris un par un, ils ont l'air anodins ; pris ensemble, ils dessinent la surface de dépendance réelle de la fabrication.

Le réflexe habituel est de choisir par notoriété ou par confort d'intégration. La grille Foyer impose l'ordre inverse : **altérité → réversibilité → érosion → coût**, tranché dans cet ordre, un étage ne se rachetant jamais par le suivant. Cet ADR applique cette grille, outil par outil, et consolide le résultat en une liste unique qu'on peut mettre en place.

Il existe une raison supplémentaire de l'écrire : un choix d'outil **se périme**. L'érosion est le seul des quatre axes qui dépende du temps — un outil qui passait le veto l'an dernier peut le manquer aujourd'hui sans que rien dans le code n'ait bougé. Une liste d'outils non révisée est une photo qui vieillit. D'où le cercle de réexamen en §6, qui fait partie de la décision et pas de son commentaire.

---

## Décision

### 1. Ce qui est imposé, c'est le format — jamais l'outil

C'est le seul engagement de fond de cet ADR ; tout le reste en découle.

| Objet | Format imposé |
|---|---|
| Findings (SAST, lint, scanners) | **SARIF** |
| Nomenclature logicielle | **CycloneDX 1.6+** |

Deux raisons, elles aussi lexicographiquement ordonnées :

1. **Réversibilité** — un outil qui exporte un format ouvert reste substituable sans réécrire le pipeline. Le veto porte alors sur une ligne de configuration, pas sur une migration.
2. **Autonomie du grain** — imposer un outil à une équipe qui n'en répond pas revient à découpler le choix de qui en assume les conséquences. Cet ADR fixe le plancher ; chaque grain (voir `../../personas/`) choisit l'outil qui le remplit.

**Cette règle a été testée une fois, en vrai.** En décembre 2024, Semgrep a restreint la licence des règles proposées à la communauté tout en gardant le moteur en LGPL — une érosion au sens strict. Opengrep, fork gouverné par un consortium de plus de dix éditeurs, a restauré les fonctionnalités retirées en restant compatible avec le format de règles Semgrep et en produisant du SARIF nativement. **La substitution s'est faite sans modification des jobs CI**, précisément parce que le contrat portait sur le format de sortie et non sur le produit. Ce n'est donc pas un principe de précaution : c'est une règle qui a déjà encaissé un incident réel, à coût nul. Elle vaut d'être maintenue pour cette raison-là.

### 2. La liste consolidée

Colonne « registre » au sens de `gates.md` : **plancher** = la CI bloque, sans exception ; **jalon** = produit un rapport, l'humain tranche en gate review.

| Gate | Outil retenu | Licence | Registre | Ce qui l'a fait passer |
|---|---|---|---|---|
| Secrets — poste | **Gitleaks** | MIT | plancher | Binaire unique, **aucun appel réseau**, hors-ligne, < 1 s, SARIF natif. Rien ne sort du poste pour détecter un motif. |
| Secrets — CI vérifié | **TruffleHog** `--results=verified` | AGPL-3.0 | plancher | Confirme qu'un secret détecté est réellement actif. Clause réseau AGPL sans effet ici : l'outil scanne, il n'est pas modifié puis republié comme service. |
| Vulnérabilités conteneur | **Trivy** | Apache-2.0 | plancher | Hors-ligne après téléchargement de la base, **aucune authentification**, couvre image + fs + IaC + secrets + licences en un binaire. Ne dépend d'aucun compte tiers. |
| SBOM — npm | `@cyclonedx/cyclonedx-npm` | Apache-2.0 | plancher | Générateur officiel de l'écosystème CycloneDX. |
| SBOM — Maven | `cyclonedx-maven-plugin` | Apache-2.0 | plancher | Idem ; `makeAggregateBom` pour le multi-modules. |
| SBOM — Python | `cyclonedx-bom` (`cyclonedx-py`) | Apache-2.0 | plancher | Idem. |
| SBOM — Rust | `cargo-cyclonedx` | Apache-2.0 | plancher | Source `Cargo.lock` **et** `cargo metadata` : respecte la combinaison de features activée à la compilation, ce qu'un simple parseur de lockfile ne permet pas. |
| SBOM — PHP | `cyclonedx-php-composer` | Apache-2.0 | plancher | Plugin Composer officiel ; identique Symfony et Drupal. |
| SBOM — .NET | `dotnet-CycloneDX` | Apache-2.0 | plancher | Même organisation OWASP CycloneDX que les précédents. |
| SBOM — image | **Syft** → CycloneDX | Apache-2.0 | plancher | Complète les SBOM applicatifs par la couche système de l'image. |
| Migrations PostgreSQL | *aucun outil* — convention `*.up.sql` / `*.down.sql` | — | plancher | Voir §4. Le gate porte sur une convention transposable, pas sur un outil de migration. |
| SAST | **Opengrep** | LGPL | jalon | Fork sous gouvernance de consortium, compatible format de règles Semgrep, SARIF natif. |
| SAST — complément Java | **SpotBugs** | LGPL | jalon | Défauts structurels que la couverture Java d'Opengrep n'atteint pas (voir §5, limite documentée). |
| SCA — Rust | `cargo-audit` | — | jalon | S'appuie sur RustSec, dont la couverture Cargo est plus précoce que celle de Trivy. Complément, pas substitut. |
| SCA — PHP | `composer audit` | — | jalon | Natif depuis Composer 2.4, base FriendsOfPHP, code de sortie non nul. |
| SCA — .NET | `dotnet list package --vulnerable` | — | jalon | Natif au SDK (≥ 5.0.200), GitHub Advisory Database. **Ne retourne pas de code de sortie non nul** — ne peut pas bloquer nativement, et on n'ajoutera pas de parsing fragile pour le lui faire faire. |
| Lint / format | clippy · ruff · ESLint · **PSScriptAnalyzer** (MIT) · `drupal/coder` (GPL-2.0) | — | jalon | Analyseurs officiels de chaque écosystème. PSScriptAnalyzer porte plusieurs règles directement sécuritaires (`PSAvoidUsingPlainTextForPassword`, `PSAvoidUsingInvokeExpression`). `drupal/coder` et `drupal-check` conditionnés à la présence de `drupal/core`. |
| Refactor PHP (migration de code pur) | **Rector** | MIT | jalon | Règles déclaratives (upgrade de version PHP, patterns) appliquées **sous le vert** des tests : la mécanique (rename, signature, dépréciations) est à l'outil ; la sémantique métier reste à l'agent + aux tests. Produit un diff, jamais un build cassé — l'humain valide en revue (`migration-projet-existant.md` phase 2). |
| Refactor Symfony / Doctrine (évolutions de stack) | **rector/rector** — rulesets intégrés `SymfonySetList` · `DoctrineSetList` (un seul paquet, MIT) | MIT | jalon | Les **indices de dépréciation des frameworks** (`trigger_deprecation` Symfony, `Doctrine\Deprecations\Deprecation`) sont la **source de vérité** du saut de version : on refactorise **leurs signaux**, pas les notes de version. Le ruleset du framework (intégrés au paquet Rector, pas des paquets séparés) fait la mécanique ; le compteur de dépréciations est un rapport de jalon (tendance décroissante), `migration-projet-existant.md` « Les évolutions de la stack de destination ». |
| Refactor ApiPlatform (annotations → attributs, patterns) | `invenso/rector` (tiers) | MIT | jalon | **Pas de ruleset officiel ApiPlatform** dans Rector : le tiers `invenso/rector` couvre annotations → attributs. Pour le reste, les dépréciations émises par `api-platform/core` (`trigger_deprecation`) sont traitées **à la main**, revue en jalon. |
| Migrations — dry-run | `sqlfluff` + application up/down sur instance éphémère | — | jalon | Un échec est coûteux à corriger avant merge, mais rien n'est perdu si on ne bloque pas dessus. |
| Vulns conteneur — 2ᵉ base | **Docker Scout** | propriétaire | jalon, **jamais seul** | Base de vulnérabilités différente de Trivy : capte des CVE que Trivy rate, et inversement. Deux bases couvrent plus qu'une. Retenu en rapport informatif uniquement — voir §5. |
| Provenance IA | *aucun outil possible* — checklist de mise en service | — | jalon | Voir §4. |
| Agrégation | **non tranché** — DefectDojo / Dependency-Track | BSD-3 / Apache | atelier dédié | Voir §5 et l'annexe de `TOOLS.md`. |

Le détail par écosystème, avec les arbitrages fins, reste dans **`TOOLS.md`** — cet ADR consolide, il ne remplace pas.

### 3. Le coût n'a tranché aucune de ces lignes

C'est le contrôle qui valide que la grille a bien été appliquée dans l'ordre. Aucun outil de cette liste n'a été retenu ni écarté sur un motif de coût : les décisions se sont toutes jouées sur les trois axes supérieurs, et pour la plupart sur les deux premiers. Là où le coût aurait pu peser — un SaaS d'agrégation clé en main contre un DefectDojo à héberger soi-même — l'altérité tranche avant qu'on ait à l'examiner.

Formulé autrement : *un outil propriétaire moins cher qui expose le code à un tiers perd sur l'altérité, et son prix n'est même pas regardé* (`arbitrage-hybride.md` §43).

---

## Ce que cette liste ne prétend pas être

À lire avant la section suivante : sans cette mise au point, « écarté » se lit comme un verdict de qualité, ce qu'il n'est pas.

**Un plancher, pas un palmarès.** Cette liste ne désigne pas les meilleurs outils du marché. Elle désigne ceux qui remplissent le contrat *sans enfermer*. Ce sont deux questions distinctes, et seule la seconde est tranchée ici. Plusieurs outils écartés sont objectivement plus aboutis que ceux retenus — les règles Pro de Semgrep vont plus loin qu'Opengrep sur Java, c'est documenté plus haut. Ce coût est accepté en connaissance de cause, il n'est pas ignoré.

**Le critère n'est pas le camp, c'est la porte de sortie.** Rien ici ne pose « open source bien, propriétaire mal ». Aucun pôle n'est bon en soi (`../../skills/arbitrage-hybride.md` §1) : ce qui qualifie un choix, c'est la **sortie possible**. Un OSS auto-hébergé qu'une équipe ne sait pas exploiter est moins réversible qu'une solution commerciale dont elle maîtrise l'export. La grille ne défend pas une famille de licences, elle défend une **capacité** — celle de partir. C'est structurel, pas tribal.

Ce n'est pas pour autant neutre : l'altérité prime sur tout, et c'est un choix assumé. Ce qui est refusé, ce n'est pas un camp — c'est l'exposition non examinée.

**Choisir une solution commerciale reste recevable.** La distinction qui décide n'est pas propriétaire / libre mais **subi / assumé** (`arbitrage-hybride.md` §4). Une dépendance héritée sans avoir été examinée se fait remonter. Une dépendance choisie, tracée, dont le prix de sortie est connu, est pleinement imputable — et c'est tout ce qui est exigé. Le choix d'exposition est toujours imputable ; ce qui ne l'est pas, c'est un choix qui n'a jamais été posé comme un choix.

**Le budget départage, il ne rachète pas.** Si un projet a les moyens d'un outil plus abouti, rien ne s'y oppose : le coût est bien un critère de la grille. Mais il vient en dernier, et un étage ne se rachète jamais par le suivant. Le budget tranche entre des options qui ont passé les filtres supérieurs ; il ne les leur fait pas passer. Un outil moins cher qui expose des données à un tiers non consentant perd sur l'altérité — et un outil plus cher qui les expose aussi perd exactement de la même façon.

**Ce que ce socle produit, même sans être optimal.** Sa valeur n'est pas d'être le meilleur outillage possible, mais de rendre l'écosystème **lisible** : chaque équipe sait ce qu'elle bloque, pourquoi, ce qu'elle expose, et ce que coûterait d'en changer. Cette maturité se gagne au moment où le plancher est posé, pas au moment où l'outil parfait est trouvé — et elle reste acquise, quel que soit l'outil qu'on décide ensuite de mettre par-dessus.

---

## Alternatives écartées

| Écarté | Axe qui tranche | Motif |
|---|---|---|
| **GitGuardian** | **altérité** | SaaS propriétaire : le code ou ses empreintes transitent par un tiers commercial. À reconsidérer seulement comme complément de gouvernance à grande échelle, **jamais comme gate bloquant**. |
| **Semgrep CE** | **érosion** | Restriction de la licence des règles communautaires en décembre 2024, moteur maintenu en LGPL. Cas d'école : l'outil n'a pas cessé de fonctionner, ses conditions d'accès ont changé. |
| **Docker Scout comme gate unique** | **érosion** | Dépendance à un compte et à la plateforme d'un éditeur unique. Conservé en complément non bloquant, où cette dépendance ne conditionne pas la capacité à livrer. |
| **Symfony Security Checker**, `local-php-security-checker` | **érosion** | Dépendaient d'un service tiers désormais retiré. Obsolètes, remplacés par `composer audit`. |
| `cargo-sbom` | maturité *(après les 3 filtres)* | Passe les trois premiers axes ; moins établi que `cargo-cyclonedx`. |
| `cdxgen` | maturité *(après les 3 filtres)* | Alternative multi-langage crédible, avec analyse de *reachability*, mais dépendance à un projet moins établi que les plugins officiels par écosystème. Réexaminable. |
| `cargo-auditable` | *sans objet* | Non substituable : embarque les dépendances dans le binaire compilé. Complémentaire, utile quand le binaire circule sans son dépôt source. |

---

## Ce que la liste ne couvre pas

Une liste qui prétend tout couvrir n'est pas défendable. Trois trous, assumés et nommés :

**SBOM PowerShell.** Aucun générateur CycloneDX dédié à la PowerShell Gallery n'est aujourd'hui assez mature ou adopté — contrairement à npm, Maven, pip, Cargo, Composer et NuGet. Produire un SBOM de façade (fichier techniquement présent, informativement vide) serait pire que de ne rien produire : ça éteindrait le signal. Les gates SBOM et conteneur sont donc **conditionnés à la présence d'un `Dockerfile`** ; beaucoup de dépôts PowerShell (scripts d'administration exécutés sur un hôte) n'en ont pas, et la question ne se pose alors pas. Point ouvert : documenter les `RequiredModules` d'un `.psd1` comme inventaire minimal, si le volume le justifie.

**Provenance IA.** Aucun outil de pipeline ne peut vérifier automatiquement qu'un système respecte une dérogation art. 6§3 de l'AI Act ou n'effectue pas de profilage — c'est un jugement sur la finalité et sur l'accès aux données, pas un fait détectable dans un diff. La gate est donc une **checklist de mise en service**, pas un job CI : version de modèle et endpoint consignés dans la configuration versionnée · juridiction d'hébergement documentée · accès au journal d'interactions restreint et finalité déclarée par écrit · évaluation art. 6§3 documentée si la fonction touche l'annexe III. À porter comme point de contrôle en revue de merge request sur tout chemin `**/ai/**` ou `**/llm/**`.

**Provenance SLSA.** Le SBOM est couvert, l'attestation de provenance ne l'est pas. Reste un angle mort de `../../skills/conformite.md` §5, exigible sous CRA (obligations pleines décembre 2027).

**Limite documentée d'Opengrep.** Sa couverture Java/Spring est bonne sur les patterns OWASP standards mais n'atteint pas la profondeur d'analyse inter-framework des règles Pro propriétaires de Semgrep. C'est le prix payé pour ne pas dépendre d'un éditeur unique ; il est compensé — partiellement, pas intégralement — par SpotBugs.

---

## Extension proposée — contrôles approfondis, sur `kit-fastapi` d'abord

**Statut** — proposé le 2026-12-02, livré dans `kit-fastapi` (stories 1 à 7), **décidé par le PO le 2026-12-02** : voir « Décisions du PO » à la fin de cette section. Les questions sont gardées telles qu'elles ont été posées.

La liste du §2 couvre l'analyse statique, les dépendances et les secrets. Elle ne dit rien de quatre contrôles que `gates.md` et `cycle-dev.md` nomment déjà sans les outiller : les tests de propriétés, le test de mutation (« un test qui reste vert quand on casse volontairement le code n'objective rien »), le fuzzing du contrat et le DAST. Cette extension passe à la grille les outils candidats, pour un seul kit. `kit-actix` et `kit-php` sont hors périmètre, l'injection de prompt aussi.

**Règle de l'extension, à la proposition : aucun nouveau blocage.** Tout ce qui suit était au registre jalon. Le PO l'a renversée (décision 1) : ces contrôles sont désormais au plancher.

### Licences, lues à la source le 2026-12-02

Chaque licence a été lue dans le fichier de licence du dépôt amont, pas dans une fiche tierce.

| Outil | Version publiée | Licence | Fichier lu | Qui tient le projet |
|---|---|---|---|---|
| **Opengrep** | v2.1.0 (2026-11-25) | LGPL-2.1 | [`LICENSE`](https://github.com/opengrep/opengrep/blob/main/LICENSE) | organisation ; consortium nommé au README (Aikido, Amplify, Endor Labs, Kodem, Orca Security, entre autres) |
| **Hypothesis** | 6.170.27 (2026-11-30) | MPL-2.0 | [`LICENSE.txt`](https://github.com/HypothesisWorks/hypothesis/blob/master/LICENSE.txt) | organisation HypothesisWorks |
| **mutmut** | 3.8.0 (2026-09-12) | BSD-3-Clause | [`LICENSE`](https://github.com/boxed/mutmut/blob/main/LICENSE) | **compte personnel** d'un mainteneur |
| **Schemathesis** | v4.34.4 (2026-11-27) | MIT | [`LICENSE`](https://github.com/schemathesis/schemathesis/blob/master/LICENSE) | organisation ; droits à « Dmitry Dygalo & Schemathesis.io », donc un éditeur |
| **OWASP ZAP** | v2.17.1 (2026-11-29) | Apache-2.0 | [`LICENSE`](https://github.com/zaproxy/zaproxy/blob/main/LICENSE) | « ZAP by Checkmarx » depuis le 2024-09-24 |

Aucun dépôt n'est archivé ; tous ont reçu un commit dans les deux jours qui précèdent la lecture.

### Le verdict, outil par outil

| Contrôle | Outil | Altérité | Réversibilité | Érosion | Verdict |
|---|---|---|---|---|---|
| Analyse statique dans le harnais | Opengrep | passe **si les règles sont locales** | SARIF natif | moteur sain ; **dépôt de règles figé** | retenu (déjà au §2), deux conditions ci-dessous |
| Tests de propriétés | Hypothesis | bibliothèque dans le processus de test, rien ne sort | tests liés à son API ; sortie = résultat pytest | rien relevé | retenu |
| Test de mutation | mutmut | local, rien ne sort | aucune ligne du kit n'en dépend | **un seul mainteneur** | retenu, signal 3 à surveiller |
| Fuzzing du contrat | Schemathesis | local, contre une cible locale | entrée = l'OpenAPI du kit ; sortie JUnit, NDJSON, HAR ; **pas de SARIF** | **un éditeur**, offre commerciale | retenu, signal 2 à surveiller |
| DAST | OWASP ZAP | local ; `-silent` coupe les requêtes non sollicitées | SARIF par gabarit de rapport | **signal 2 déjà survenu** | retenu sous surveillance |
| Modèle de menaces STRIDE | *aucun outil* : Markdown du kit | — | — | — | sans objet |
| Accès aux données d'autrui, toutes routes | *aucun outil nouveau* : pytest sur l'OpenAPI | — | — | — | sans objet |

Le coût n'a tranché aucune ligne (§3 reste vrai). Il fixe seulement le périmètre du test de mutation : domaine et application, pas les adaptateurs.

**La preuve d'altérité est la même pour les cinq outils, et elle est mécanique.** Chaque script du harnais lance son outil dans un conteneur sans accès au réseau extérieur (`--network none`, ou un réseau Docker interne quand l'outil doit joindre la cible). Si le rapport sort, rien n'a eu besoin de sortir. C'est à poser dans chaque story, pas à croire sur la documentation.

### Ce que la lecture à la source a fait remonter

**Opengrep n'a pas d'image Docker officielle.** Le projet publie des binaires signés par Cosign (`.sig` et `.cert` à côté de chaque binaire de la version). L'image `opengrep/opengrep:v1.25.0` que citent les seize modèles de `github/` et `gitlab/` est introuvable sur Docker Hub le 2026-12-02 (404 de l'API, refus au `docker manifest inspect`). Conséquence pour le harnais : « image épinglée par empreinte » devient « binaire de la version, empreinte SHA-256 écrite dans le script, signature vérifiée », exécuté dans une image de base déjà épinglée. Les seize modèles sont à corriger dans une story à part : ce sont des exemples, ils ne tournent pas ici, mais un projet qui les copie obtient un job qui échoue.

**Les règles sont une dépendance distincte du moteur.** `opengrep/opengrep-rules` est une copie de `semgrep-rules` sous LGPL-2.1 **avec la clause « Commons Clause »** (interdiction de vendre un service dont la valeur vient des règles), et son dernier commit date du 2025-01-26. Le moteur vit, ce jeu de règles non : signal 3. Les modèles appellent `--config auto` : l'aide d'Opengrep v2.1.0 (lue le 2026-12-02) dit que cette option télécharge les règles depuis le registre de Semgrep et lui envoie l'URL du projet. C'est un échec d'altérité : elle est à remplacer par des règles versionnées dans le dépôt. Proposition pour le kit : un petit jeu de règles **versionné dans le kit**, écrit pour son architecture (requête SQL construite par concaténation, secret comparé sans temps constant, route sans dépendance d'identité), et aucune règle téléchargée à l'exécution.

**ZAP a changé de gouvernance.** Le 2024-09-24, le projet [a annoncé](https://www.zaproxy.org/blog/2024-09-24-zap-has-joined-forces-with-checkmarx/) que Checkmarx emploie ses trois responsables et « aura une influence directe sur la feuille de route » ; la licence Apache-2.0 et le contrôle par l'équipe du projet sont maintenus. C'est le signal 2 du cercle de réexamen. Il ne fait pas sortir l'outil : le rapport est en SARIF, rien dans le kit ne dépend de ZAP, et le quitter coûte un script. Il le place sous surveillance : un changement de licence ou la fin de l'image publique déclenche le réexamen.

**mutmut tient à une personne.** Publication régulière, mais compte personnel. Le coût de sortie est nul (une section de configuration, aucun test modifié), donc l'outil passe ; l'abandon se constatera à la date de la dernière version.

**Hypothesis lie les tests à son API.** C'est la seule dépendance de cette extension qui entre dans du code écrit à la main. Elle est bornée aux tests de propriétés, jamais livrée (`requirements-dev.txt`), et la MPL-2.0 ne porte que sur les fichiers de Hypothesis lui-même. Le mode déterministe (`derandomize`, sans base d'exemples) donne le même résultat en local et en CI ; il renonce en échange à explorer de nouveaux cas d'un passage à l'autre.

### Le format : SARIF ne couvre pas tout

Le §1 impose SARIF pour les *findings*. Trois de ces outils ne produisent pas des findings mais des **résultats de tests** (Hypothesis, Schemathesis) ou un **score** (mutmut), et aucun des trois n'exporte de SARIF. Écrire un convertisseur maison pour tenir la lettre du §1 fabriquerait le « parsing fragile » que le §2 refuse à `dotnet list package`. Proposition : SARIF reste imposé à Opengrep et à ZAP ; les résultats de tests sortent en **JUnit XML**, format que pytest et Schemathesis écrivent nativement ; le score de mutation sort en JSON par la commande de l'outil. C'est une extension du contrat de format, donc une décision (question 4).

### Les questions rendues au PO

Posées avant la décision, chacune avec l'argument et une recommandation. La réponse du PO suit.

1. **Promouvoir un contrôle au plancher ?** Le critère de `gates.md` est « objectivable **et** irréversible ». Aucun des cinq ne le remplit : un défaut trouvé demain par le fuzzing ou par ZAP coûte plus cher, il n'est pas perdu. Recommandation : aucun au plancher. Un cas mérite d'être regardé à part, et ce n'est pas une promotion au plancher : les tests de propriétés en mode déterministe et le test d'accès aux données d'autrui sont des **tests** au sens de `cycle-dev.md`, pas des analyseurs. Leur place naturelle est le gate `pytest`, qui bloque déjà. Ils sont livrés en rapport, hors de ce gate, tant que le PO ne l'a pas décidé.
2. **Activer le mode actif de ZAP ?** Le mode passif lit le trafic du parcours e2e ; le mode actif attaque. Recommandation : actif seulement contre la cible jetable du harnais, sur un réseau Docker interne ; **jamais** contre un hébergement infogéré, qui appartient à un tiers et dont les conditions d'usage s'appliquent (altérité).
3. **Créer une règle qui signale toute exigence `SEC-xxx` sans test ?** Elle est objectivable (l'identifiant figure dans un test ou non). Elle n'est pas irréversible, et elle peut passer au vert sur un test qui cite l'identifiant sans rien prouver : le risque d'« assurance fausse » que `gates.md` décrit pour la provenance IA. Recommandation : oui, en rapport de jalon dans `verify`, relu par le gardien de la classe de tests ; non en règle bloquante.
4. **Admettre JUnit XML à côté de SARIF** pour les résultats de tests (section précédente) ? Recommandation : oui.

### Décisions du PO (2026-12-02)

1. **Au plancher : oui.** Motif : le kit sert à des projets dont le code est généré et peu relu ; la gate review qui triait les rapports de jalon n'a pas lieu. Le critère de `../../skills/gates.md` gagne un second motif d'entrée (« revue humaine faible ») ; la recommandation « aucun au plancher » n'est pas retenue. Montent au plancher, dans `harness/ci.sh` : analyse statique, fuzz du contrat, DAST, mutation. Chacun rougit sur un constat absent de son tri versionné (ou un score sous son seuil), et rougit aussi quand il ne produit pas son rapport.
2. **Mode actif de ZAP : oui, s'il apporte quelque chose.** Mesuré avant de décider : voir `../../kit-fastapi/harness/dast/TRIAGE.md`, « Le mode actif apporte-t-il quelque chose ? ». Toujours contre la cible jetable seulement, jamais contre un hébergement.
3. **Exigence de sécurité sans test : bloquante.** C'est l'état livré (`trace-sec` dans `ci.sh`). Le risque d'un test qui cite l'identifiant sans rien prouver reste : il est tenu par la relecture des gardiens de tags et par le test de mutation, pas par ce gate.
4. **JUnit XML comme format de contrat : non.** JUnit XML n'est pas lié à Java : c'est le format de rapport de tests que pytest et Schemathesis écrivent nativement. Le PO ne l'impose pas. Conséquence : le contrat de format reste SARIF pour les constats ; pour un résultat de test ou un score, le verdict est le **code de sortie** du gate (contrat de `../../pilote/gates/README.md`), et l'artefact de l'outil est gardé tel qu'il le produit (JUnit pour Schemathesis, JSON pour mutmut), sans être une obligation du contrat.

Deux contrôles déjà bloquants sont **gardés** : `trace-sec` et l'accès aux données d'autrui énuméré sur toutes les routes du contrat (gate `unit`).

### Ce que cette extension ne fait pas

Elle ne mesure rien : aucun de ces outils n'a encore tourné sur le kit, et les durées restent à constater story par story. Elle ne passe à la grille aucune alternative à ZAP ni à mutmut ; si l'un des deux sort, le remplaçant sera examiné à ce moment-là.

---

## L'agrégateur — le seul choix laissé ouvert, et pourquoi

Tous les autres outils de cette liste sont substituables sans dommage : leur contrat de sortie (SARIF, CycloneDX) garantit qu'un remplacement ne coûte qu'une ligne de configuration. **L'agrégateur ne partage pas cette propriété, et c'est structurel.**

Il accumule trois choses qu'aucun format d'échange ne capture :

1. **L'historique de triage** — chaque finding marqué faux positif, accepté comme risque ou lié à un ticket porte un raisonnement humain. CycloneDX et SARIF décrivent l'état d'un scan, pas la décision prise dessus.
2. **La déduplication apprise** — la fusion des doublons entre scanners différents (le même CVE remonté par Trivy et par un SCA applicatif) suit des règles qui s'affinent avec l'usage. Ce savoir ne s'exporte pas proprement.
3. **Le graphe produit ↔ composant ↔ vulnérabilité dans le temps** — la valeur d'un agrégateur est cumulative, pas instantanée.

Changer d'agrégateur après plusieurs mois ne se fait donc pas en remplaçant une ligne de pipeline : ça se fait en acceptant de perdre l'historique de triage, ou en migrant à la main. **C'est la définition Foyer d'un choix irréversible** — d'où le veto complet, quand tous les autres outils de cette liste en sont dispensés, et d'où l'atelier de sélection que les autres ne méritent pas.

**DefectDojo** (BSD-3-Clause, projet phare OWASP, auto-hébergeable, plus de 200 formats de scanners en entrée) et **Dependency-Track** (OWASP également, spécialisé SBOM/VEX, consomme nativement le CycloneDX déjà produit par tous les gates de cette liste) passent tous deux les trois premiers filtres. Aucun n'est présenté ici comme *le* choix : seulement comme les deux candidats survivants, ce qui justifie l'atelier. Le choix définitif — l'un, l'autre, ou les deux en tandem (DefectDojo pour les findings de code, Dependency-Track pour la supply chain) — se documente séparément, **avec les personnes qui en répondront une fois déployé**.

Tant qu'il n'est pas tranché, chaque rapport produit reste un artefact CI isolé : consultable, non centralisé. **Ce n'est pas bloquant pour démarrer** — les gates protègent dès leur activation, indépendamment de l'agrégation. Seule la vision transversale (« quel produit est le plus exposé cette semaine, tous scanners confondus ») manque.

---

## Le cercle de réexamen

Cette liste est un artefact comme un autre : elle tourne sur la primitive (`../../Boucle-de-retroaction.md`), sans quoi elle devient la dette textuelle que personne ne maintient.

- **Conception** — le critère est posé d'avance : la grille de veto. Falsifiable : un outil qui échoue à un axe sort, quel que soit son confort d'usage ou le temps déjà investi dedans.
- **Construction** — mise en place dans un projet consommateur (voir §Mise en place).
- **Résultat** — les gates tournent et produisent du SARIF / CycloneDX.
- **Évaluation** — *l'outil qui objective la liste, c'est la veille sur ses quatre signaux d'érosion.* Ils sont objectivables, pas affaire de ressenti :
  1. **changement de licence ou des conditions d'accès** — le signal Semgrep, celui qui a déjà déclenché une substitution ;
  2. **changement de gouvernance** — rachat, passage d'un consortium à un éditeur unique, changement de modèle économique ;
  3. **abandon** — date du dernier commit, réactivité aux CVE, réponse aux issues de sécurité ;
  4. **le format de sortie cesse d'être standard ou complet** — c'est le plus grave : c'est le contrat de réversibilité lui-même qui lâche.
- **Amélioration** — réexamen du veto sur l'outil concerné, substitution si l'axe est manqué, mise à jour de cet ADR.

**Cadence.** Rattachée à la méta-boucle ADR/ADM tenue par l'architecte solution, dont le rythme suit celui des gate reviews du barreau déployé (`Boucle-de-retroaction.md` §La méta-boucle). Aucune échéance calendaire n'est inventée ici : le dispositif a déjà son horloge, on s'y branche. S'y ajoute un déclenchement **événementiel** dès qu'un des quatre signaux se produit — l'érosion n'attend pas la prochaine revue.

**Condition de sortie.** Cette liste ne se referme pas ; ce qui se referme, c'est le réexamen d'un outil donné. Une substitution au **plancher** change ce qui bloque la fabrication → point qui engage → **l'humain valide**.

**Angle mort surveillé.** *« Assez fiable pour qu'on cesse de vérifier »* vise ici deux cibles précises : le SBOM et la provenance IA. Ce sont les gates qu'on est tenté de couper après plusieurs cycles sans rien trouver — et c'est exactement le moment où l'information qu'ils capturent redevient irremplaçable si on les coupe.

---

## Mise en place — une story habilitante

Sans outil pour objectiver, pas d'Évaluation, donc pas de cercle : **mettre en place ces gates est une story**, et elle précède celles qui en dépendent (`Boucle-de-retroaction.md` §Corollaire ; forme aboutie dans `../../skills/bootstrap-delivrabilite.md`). Ordre à respecter :

1. **Le plancher d'abord** — secrets, puis SBOM, puis conteneur. C'est ce qui capture de l'information irrécupérable : un secret poussé est fuité et la rotation ne défait pas la fuite ; l'arbre de dépendances d'un build passé ne se reconstitue pas après coup. Chaque jour sans ces trois gates est une perte sèche, pas un report.
2. **Le registre jalon ensuite** — SAST, lint, SCA, couverture, en rapport, sans blocage. Utile immédiatement, mais rien n'y est perdu pendant qu'on attend.
3. **L'agrégateur en dernier** — et seulement après l'atelier de sélection.

Les templates de `github/`, `gitlab/` et `workstation/` sont des **exemples dont on s'inspire**, à réinstancier selon les stacks réelles du projet — pas un livrable à copier tel quel.

---

## Conséquences

**Ce qu'on gagne.** Une surface de dépendance connue et défendable : pour chaque outil, on sait sur quel axe il a été retenu et ce qu'il faudrait pour l'écarter. Le plancher ferme l'angle mort n°1 de `conformite.md` §5 (SBOM). Le contrat de format rend chaque substitution future bon marché.

**Ce qu'on paie.** Opengrep coûte de la profondeur d'analyse Java face aux règles Pro de Semgrep. L'auto-hébergement de l'agrégateur coûte de l'exploitation là où un SaaS n'en coûterait pas. Refuser Docker Scout comme gate unique impose de faire tourner deux scanners. Ces coûts sont assumés : ils achètent des axes supérieurs au coût.

**Ce qui reste ouvert.** L'agrégateur (atelier). Le SBOM PowerShell (pas d'outil). La provenance SLSA (angle mort `conformite.md`). Ces trois points sont des entrées de backlog, pas des oublis.

---

*Dérivé du Manifeste Maury (CC BY-SA 4.0).*
