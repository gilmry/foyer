# arbitrage.md — points irréversibles & protocole

> Fait autorité : [`../skills/arbitrage-hybride.md`](../skills/arbitrage-hybride.md).
> Ici : la liste opérationnelle des points et le **protocole** que l'agent applique.

## Règle d'or

**L'IA prépare et présente la preuve ; l'humain décide la _modalité_ — jamais la destination.**
La destination (kit hexagonal + contrat matérialisé + îlots-first) est **fixée**. Ce qui se
tranche : *timing, séquençage, mécanique de bascule, rollback, dérogations tracées en ADR*.

### Filtre « vibe codeur » (PO non-développeur) — appliquer AVANT de poser toute question

Un point ne remonte au PO **que s'il est irréversible ET formulable en langage métier**. Tout
choix **technique réversible** est **tranché par l'agent** avec le défaut de
[`defaults.md`](defaults.md), **annoncé en une phrase**, sans vote. En particulier :
- **Archétype, pile, ORM/SQL, base de dev, substrat** = **défauts annoncés**, jamais des questions.
- On reformule toujours en métier : « supprime-t-on définitivement ? » (oui) plutôt que
  « hard delete ? » (non). Si un mot devrait être googlé par le PO, **c'est un défaut, pas une
  question** (friction F1 du dogfood n°1).

## Protocole (à chaque point atteint)

1. **Ne pas exécuter la bascule.**
2. **Assembler la preuve** exigée par le point (voir tableau) et la joindre au registre.
3. **Écrire une entrée 🔴 « arbitrage en attente »** dans le registre d'état (section Arbitrages).
4. **Présenter à l'humain** : l'état, la preuve, et une **question de modalité** avec 2–3 options.
5. **S'arrêter** et rendre la main. Ne rien committer d'irréversible.
6. Quand l'humain tranche → **ADR** (décision + pourquoi + alternatives écartées), déplacer
   l'entrée en ✅ dans le registre, puis exécuter la modalité choisie.

## Points irréversibles — RÉTROFIT

| # | Point | Preuve que l'IA assemble | Question de modalité (humain) |
|---|---|---|---|
| 0 | **Bascule de stack** (projet pas sur ApiPlatform+Doctrine) | Analyse coût/bénéfice : rebase préliminaire vs coexistence deux stacks ; tests 4 couches + caractérisation du périmètre | Quand ? rebase global ou strangler périmètre par périmètre ? re-recette prod ? |
| 1 | **Bascule backend** (SQL inline retiré, front sur client généré) | Contrat matérialisé (spec+client+routes), tests 4 couches + caractérisation verts | Front et back basculent ensemble ? calendrier opérationnel ? |
| 2 | **Bascule frontend D2** (rendu îlots-first) | E2E vert **+ régression visuelle verte** (goldens, tolérance définie), ancien rendu côte à côte | Lance-t-on l'écran îlots ? quels parcours sont « critiques » (filmés) ? |
| 3 | **Suppression d'un périmètre legacy** | Tests 4 couches + caractérisation ; trafic basculé (ou dark) | Timing (pic d'activité ? fenêtre de maintenance) ? procédure de rollback ? |
| 4 | **Suppression / reversion d'une migration en prod** | Analyse d'impact données ; la migration n'affecte aucun périmètre migré | Reverser maintenant ou attendre ? données perdues ? qui assume ? |
| 5 | **Passage à l'architecture engagée** (phase 4) | Diagnostic des 7 dimensions **re-mesuré, tout vert** | L'architecture est-elle engagée ? dérogations acceptables (ADR) ? |

## Points d'arbitrage — CONCEPTION (portes nouveau & release)

| Point | Preuve / analyse | Traitement |
|---|---|---|
| **Choix d'archétype** | `bmad/archetypes.md` : inféré du brief (état persisté + écran → full-stack ; etc.) | **Défaut auto-tranché** par l'agent, annoncé en une phrase (`defaults.md`). Pas une question au PO non-dev. Ne remonte que si le **cadrage métier** est ambigu, et alors en langage clair (« une seule liste ou des comptes ? ») |
| **Découpage de release** | Backlog de stories « Agent IA Ready » + chiffrage `../skills/abaque-cout-capacite.md` | Question **métier** au PO : quel périmètre / quel ordre (pas de jargon) |
| **Choix ou rescaling du barreau** (Scrum → Nexus → SAFe) | Gantt en passes d'agent (`roles/pilotage.md`) : parallélisme réel, points de concours, nombre de flux | **Point irréversible**, protocole complet : le pilotage propose l'ADR, l'architecte solution le trace, l'humain valide |
| **Report du frontend D2** | Mesure de dérive de rendu (rendu serveur ? SPA ? code mort ?) | **Auto-tranché** : si pas de dérive, report sur ADR — sinon migration D2. Pas de question technique au PO |

## Points irréversibles — PROMOTION et EXPLOITATION *(v0, à recaler, cf. `journeys/exploitation.md`)*

| Point | Persona | Preuve que l'IA assemble | Question de modalité (humain) |
|---|---|---|---|
| **Promotion d'une branche** | arbitre de promotion | gate `promotion` vert : vitrine, gates, quatre classes exécutées | Promue, ou renvoyée avec quelle preuve manquante ? |
| **Durcissement** | platform engineer | écart observé, configuration proposée, impact sur les services | Quand l'appliquer ? fenêtre de maintenance ? retour arrière ? |
| **Mapping branche → environnement** | platform engineer | carte actuelle et proposée, environnements protégés | Quelle branche alimente quel environnement ? qui approuve ? |
| **Migration de schéma en production** | platform engineer, rôle `roles/deployeur-heberge.md` (étape B2) | la différence du dossier des migrations entre le commit en service et le head, la migration et son retour, analyse d'impact données (`../skills/gates.md`, archétype stateful) | Quand ? sauvegarde vérifiée (restauration essayée) avant ? que fait-on si le smoke est rouge après la migration ? |
| **Rotation de secret** | platform engineer | portée du secret, consommateurs, procédure de bascule | Maintenant ou planifiée ? qui vérifie la reprise ? |
| **Bascule de domaine vers un nouvel hébergement** (DNS) | platform engineer, rôle `roles/deployeur-heberge.md` | reprise prouvée contre la source (`../skills/deploiement-heberge-infogere.md`), connexion réelle faite ou « connexion non prouvée », bascule testée en forçant la résolution, certificats repris, retour arrière écrit | Quand bascule-t-on ? qui change le DNS (toujours l'humain) ? combien de temps garde-t-on l'ancien site ? |
| **Passage à des données réelles** sur un hébergement infogéré | platform engineer, rôle `roles/deployeur-heberge.md` | conditions générales de l'hébergeur relevées (`../skills/conformite.md`), nature des données, mentions légales et registre des traitements à jour | Ouvre-t-on à de vrais utilisateurs maintenant ? quelles données n'iront jamais chez cet hébergeur ? |
| **Instance dégradée après retour arrière** | platform engineer, rôle `roles/deployeur-heberge.md` (étape B7) | les deux smokes rouges (étape, code de sortie), la version livrée et la version restaurée, le journal du site | Répare-t-on en avant ou restaure-t-on une sauvegarde ? qui prévient les utilisateurs ? |
| **Dépréciation d'une capacité adoptée** | support engineer | signaux d'adoption, utilisateurs touchés, alternative | Préavis ? migration des utilisateurs ? |
| **Choix de tier / destination de stockage** | estimateur capacité-coût | impact mémoire et € sur 2-3 jalons (abaque) | Quel tier ? à quel seuil reconsidérer ? |
| **Recommandation no-go du pentester ou du chasseur de failles** | pentester (brique), AppSec qui a trié la chasse (ensemble), arbitre de promotion | findings reproductibles, sévérité retenue, périmètre testé et ses limites | Quoi corriger ou mitiger avant promotion ? (un finding d'altérité ou de réversibilité ne s'accepte pas) |
| **Correctif de sécurité avec montée majeure** | mainteneur sécurité (`../skills/correctif-securite.md`) | gates verts, régression visuelle, passage du testeur exploratoire, ruptures annoncées par la dépendance | Livrer maintenant, ou mitiger d'abord ? |
| **Risque accepté au-delà du délai du plan** | mainteneur sécurité | sévérité retenue, absence de correctif, mitigation posée | Jusqu'à quelle date ? qui réexamine ? (ADR daté) |
| **Notification à une autorité** (CRA, NIS2) | mainteneur sécurité, platform engineer | faits, produits et versions touchés, mesures prises, délais applicables vérifiés | Notifier qui, et quand ? |
| **Migration qui ne se découpe pas** pendant une mise à jour progressive (E1ter) | platform engineer (`../skills/deploiement-progressif.md`) | pourquoi élargir puis resserrer ne s'applique pas, sauvegarde restaurée, critère de retour arrière | Arrête-t-on le service le temps de la migration ? quand ? |
| **Refus, restriction ou effacement malgré une obligation** (porte `export`) | DPO, juriste contrats (`../skills/export-donnees.md`) | la demande, l'identité vérifiée, la base légale qui s'y oppose | Refuse-t-on, restreint-on, ou efface-t-on ? (avis qualifié) |
| **Premier envoi de données réelles à un fournisseur de modèle** (agent dans le produit) | architecte, DPO (`../skills/agents-workflows.md`) | fournisseur et juridiction, données envoyées et minimisation, gate `agents` vert, flux ajouté à la cartographie des données, mention à l'utilisateur | Quel fournisseur (souverain ou tiers) ? quelles données n'y partent jamais ? agent activé par défaut ou à la demande ? |
| **Date de fin d'un produit** (décommissionnement D0) | PO, juriste contrats (`../skills/decommissionnement.md`) | usage réel, coût, contrats et préavis dus, texte d'annonce | À quelle date ? quel préavis ? |
| **Destruction** (décommissionnement D4) | platform engineer, DPO | D1 à D3 fermées : sauvegarde restaurée, exports accusés, gate `restauration-archive` vert | Détruit-on maintenant ? (jamais automatisé, même gates verts) |
| **Fichier du socle modifié par le projet** (phase K, règle K1) | lead developer | le fichier, son diff avec le kit, la raison de la modification si elle est connue | Le rendre au kit (et perdre la modification), ou le sortir du socle par ADR du projet ? |
| **Reprise d'un changement cassant du kit** (phase K, ou correctif 🔒⚠️ en E1bis) | lead developer, mainteneur sécurité si 🔒 | l'entrée du journal et sa conduite (ce qui casse, avant, après, retour arrière), gates verts sur la reprise | Reprendre maintenant, plus tard, ou refuser (et avec quelle mitigation) ? |
| **Déploiement d'une variante, test de prix** | growth engineer (`../skills/experimentation.md`) | fiche d'expérience complète, ratio d'échantillon, garde-fous | Déployer ou retirer ? pour un prix : avis juridique obtenu ? |

### Livraison de routine : ce qui arrête, ce qui n'arrête pas

Un **redéploiement** (instance déjà en service, phase L des parcours, séquence B du rôle
`roles/deployeur-heberge.md`) est livré par l'agent **sans question** quand tous les gates
bloquants sont verts.

- **Le seul arrêt d'un redéploiement est la migration de schéma** (décision du superviseur,
  2026-11-18, gilmry/foyer#41). L'agent s'arrête **avant tout envoi**.
- **La bascule de domaine et le passage à des données réelles restent des arrêts.** Ils ne sont
  pas levés : ils ne se présentent simplement jamais dans un redéploiement, qui ne touche ni au
  DNS ni à la nature des données. Ils appartiennent au premier déploiement ou à la reprise
  (séquence A). *Recommandation de gilmry/foyer#43, retenue par défaut le 2026-11-18 : à
  confirmer par le superviseur ; l'infirmer se trace en ADR.*
- **Un correctif de sécurité mineur est une livraison de routine** : branche tirée du tag en
  production, gates verts, séquence B. Seule la montée **majeure** s'arrête (ligne « Correctif de
  sécurité avec montée majeure »).
- **Livrer n'est pas promouvoir** : on livre le head d'une branche dont la promotion est déjà
  jugée (ligne « Promotion d'une branche »). La livraison ne rouvre pas cette question.
- **Le retour arrière automatique n'est pas un arbitrage** : remettre la version précédente après
  un smoke public rouge est réversible et prévu ; l'agent le fait, puis l'annonce et l'écrit au
  registre. Il ne vaut que sans migration de schéma : avec une migration, la conduite en cas
  d'échec fait partie de la question posée ci-dessus.

## Séquençage (arbitrage modal, pas destination)

L'IA **produit l'ordre optimal** des périmètres (priorité par dérive mesurée, puis dépendances) ;
l'humain peut l'**infléchir** pour raison opérationnelle (urgence, équipe, calendrier), mais
part de la proposition de l'IA. À tracer au registre.
