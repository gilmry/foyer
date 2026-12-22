# Parcours NOUVEAU PROJET (greenfield)

> Fait autorité : [`../../skills/bootstrap-nouveau-projet.md`](../../skills/bootstrap-nouveau-projet.md)
> pour l'instanciation du kit, [`../../bmad/BMAD-Conception.md`](../../bmad/BMAD-Conception.md)
> pour la conception. On **part de zéro** : le kit `foyer/kit-php` est la destination et le point
> de départ. La conception BMAD précède tout code.

## Phase A — Conception BMAD (avant tout code)
- **Rôle** : [`../roles/conception-bmad.md`](../roles/conception-bmad.md)
- **Faire** (personas `../../bmad/personas/` + livrables `../../bmad/livrables/`) :
  1. **Analyste** → *product-brief* (problème, valeur, contraintes).
  2. **Product Manager** → *PRD* + *epics/stories*.
  3. **Architecte** → choix d'**archétype** (`../../bmad/archetypes.md`) + *architecture*.
  4. **Scrum Master / Validateur** → backlog de **stories « Agent IA Ready »** validées.
- **Chiffrage** : [`../../skills/abaque-cout-capacite.md`](../../skills/abaque-cout-capacite.md).
- **Arbitrage** : choix d'archétype (fixe les gates conditionnels) — cf. `../arbitrage.md`.
- **Sortie** : backlog priorisé « Agent IA Ready » + archétype engagé (inscrits au registre).

## Phase A bis — Pilotage (entre le PASS et le code)
- **Rôle** : [`../roles/pilotage.md`](../roles/pilotage.md) (persona `../../personas/chef-de-projet.md`)
- **Faire** : WBS → dépendances déclarées → Gantt en passes d'agent → vagues et barrières → coût
  comparé à la target de challenge → proposition de barreau.
- **Arbitrage** : **choix du barreau** (irréversible) et validation du Gantt — cf. `../arbitrage.md`.
- **Sortie** : Gantt validé par l'humain, vagues et répartition des rôles inscrites au registre.

## Phase B0 — Résoudre le kit (déterministe, jamais bloqué)

Avant de « poser le kit », l'agent le **résout lui-même** (le PO ne fournit aucun indice) :

1. **Kit fourni** dans le dépôt Foyer (`../../kit-php/` et, à terme, les autres de
   [`../../KITS.md`](../../KITS.md)) → choisir celui qui colle à l'archétype/pile (défaut annoncé,
   cf. [`../defaults.md`](../defaults.md)) et l'instancier : `bash docker/build.sh` puis
   `bash harness/ci.sh` doivent passer **à vide/à froid** avant d'ajouter le domaine métier.
2. **Sinon, chercher un seed local** : repos frères du même archétype/pile — motifs
   `*-retrofit-test`, `kit-*`, projets voisins exposant `src/{Domain,Application,Adapter,Http}`.
   Un seed trouvé sert de **gabarit** (on copie le squelette, on retire ses périmètres, on garde
   harnais/gates/codegen/îlots).
3. **Sinon, scaffolder** un squelette minimal conforme à l'archétype (couches + harnais + un gate
   plancher qui passe « à vide »).
4. **Choisir le substrat** (cf. `../parcours.md` 0bis) : si le runtime du kit n'est pas installé,
   exécuter les gates via conteneur. Inscrire kit (avec son origine, geste 1 de la phase B) + substrat au registre, **en une phrase au PO**
   (défaut annoncé, cf. [`../defaults.md`](../defaults.md)), puis continuer sans attendre.

> La pile concrète est un **défaut annoncé**, pas une question au PO (friction F1/F2 du dogfood n°1).

## Phase B — Bootstrap du kit (les 7 gestes)
- **Rôle** : conception-bmad → puis extracteur-couche / frontend-ilots pour le 1er domaine.
- **Gestes** (`../../skills/bootstrap-nouveau-projet.md`) :
  1. Kit résolu en B0 → poser le squelette correspondant, et noter au registre son **origine** :
     `kit-<nom> @ <commit Foyer> (date)`, lue par `git -C <dépôt Foyer> rev-parse --short HEAD`, et
     la même valeur sans la date dans la clé `kit-origine` de l'en-tête machine (lue par le cockpit).
     Le socle du kit (`socle.txt`) ne se modifie pas dans le projet ; son journal
     (`EVOLUTIONS.md`) dira ce qu'il faudra reporter
     ([`../ADR-evolution-des-kits.md`](../ADR-evolution-des-kits.md)).
  2. **Reproductibilité** en une commande (`../../skills/bootstrap-delivrabilite.md`).
  3. **Vérifier le kit** (gates verts « à vide ») — [`../gates/README.md`](../gates/README.md).
  4. **Premier domaine** : Domaine pur → cas d'usage → adaptateurs → contrat (ordre des couches).
  5. **Frontend découplé + 3 harnais** : parcours de référence unique → E2E (gate) **+**
     régression **visuelle** (goldens) **+** **doc vivante** (preuve de valeur, filmée) —
     [`../roles/frontend-ilots.md`](../roles/frontend-ilots.md). Les trois angles vont **jusqu'au
     bout automatiquement** (DoD de `../parcours.md`), sans que le PO les réclame.
  6. **AGENTS.md du projet** (le contrat agent) : dérivé du kit — architecture + sa loi,
     commandes de gates **dans le substrat retenu**, harnais, règles de l'agent.
  7. **Points irréversibles** posés (cf. `../arbitrage.md`).
- **Sortie** : squelette exécutable, **tous les gates 🟢 jusqu'à la preuve de valeur** (E2E +
  visuel + vitrine), 1re story livrée. La preuve de valeur (vitrine) est produite, pas différée.

## Phase M — Maquette cliquable (facultative, avant le back)
- **Déclencheur** : le contrat issu de la conception existe, et l'écran gagne à être vu avant que
  le back soit construit (un parcours nouveau, un écran dense, un utilisateur à convaincre). Sinon,
  la phase est sautée.
- **Rôle** : [`../roles/frontend-ilots.md`](../roles/frontend-ilots.md), sous le persona
  [`../../personas/chercheur-ux.md`](../../personas/chercheur-ux.md), skill
  [`../../skills/retouche-ux.md`](../../skills/retouche-ux.md) (§ La maquette), dans le mode
  maquette de l'atelier du kit : front seul, API simulée depuis le contrat et ses exemples.
- **Faire** : construire et montrer l'îlot à un utilisateur ; vibe coding libre dans l'îlot.
  L'écran ne peut montrer que ce que le contrat offre ; s'il lui manque un champ ou une règle :
  **arrêt**, demande de changement de domaine, retour à la conception. Le contrat ne change pas
  dans la maquette.
- **Sortie** : l'îlot commité, construit sur le client généré, qui servira tel quel sur le vrai
  back ; les demandes de changement de domaine au backlog.

## Phase C — Cycle-dev sur le backlog
- **Rôle** : extracteur-couche + frontend-ilots, boucle `../../skills/cycle-dev.md` (rouge/vert/bleu).
- **Faire** : dérouler les stories « Agent IA Ready », un commit par étape conclusive, la doc
  vivante s'enrichit du même parcours de référence.
- **Gardiens** (rôle [`../roles/gardien-de-tags.md`](../roles/gardien-de-tags.md), un agent qui
  n'a pas écrit les tests) : pour chaque story,
  1. **fin du rouge** : `@negative`/`@edge` (testing engineer) et `@security` (architecte
     sécurité). Un `RENVOI AU ROUGE` empêche le vert ;
  2. **au bleu** : les mêmes classes (testing engineer, AppSec), à partir de la matrice du gate
     `trace-sec` pour `@security`. Regroupable par vague si le registre le dit ;
  3. `@happy` : question posée au PO, jamais jouée par un agent.
  Toute trouvaille devient une story du backlog, `@security` devant.
- **Pentester** (persona [`../../personas/pentester.md`](../../personas/pentester.md), skill
  [`../../skills/test-intrusion-web.md`](../../skills/test-intrusion-web.md)), produit exposé
  seulement : **sixième temps de chaque story**, après la revue des gardiens au bleu, sur la cible
  jetable. Une faille confirmée renvoie la story au rouge ; aucune surface exposée touchée : « sans
  objet », avec la raison.
- **Sortie** : incréments prêts, gates verts (`trace-sec` compris), revues des gardiens au
  registre, preuve de valeur à jour.

## Phase U — Retouche UX (facultative, quand l'écran gêne)
- **Déclencheur** : un utilisateur réel revoit l'écran et bute (« je n'y arrive pas », pas « c'est
  faux »), ou une doléance d'ergonomie routée par [`../signaux.md`](../signaux.md). Aucun
  déclencheur : la phase est sautée.
- **Rôle** : [`../roles/frontend-ilots.md`](../roles/frontend-ilots.md), sous le persona
  [`../../personas/chercheur-ux.md`](../../personas/chercheur-ux.md), skill
  [`../../skills/retouche-ux.md`](../../skills/retouche-ux.md), dans le mode atelier du kit.
- **Faire** : retoucher l'îlot (composants, styles, libellés, enchaînement des écrans), gates
  structurels rejoués à chaque sauvegarde. Si la retouche touche le contrat ou le domaine :
  **arrêt**, demande de changement de domaine au backlog, retour à la conception.
- **Sortie** : l'écran revu par l'utilisateur, les retouches commitées, gates verts ; les
  demandes de changement de domaine au backlog.

## Phase R — Réfuter l'ensemble, à l'intégration (produit exposé, avant de livrer)
- **Déclencheur** : l'**intégration rassemble toutes les briques** du backend, chaque story passée par
  ses six temps ([`../../skills/cycle-dev.md`](../../skills/cycle-dev.md)), gates verts. Produit non
  exposé : la phase est **sans objet** et le registre le dit.
- **Persona** : [`../../personas/chasseur-de-failles.md`](../../personas/chasseur-de-failles.md),
  skill [`../../skills/chasse-aux-failles.md`](../../skills/chasse-aux-failles.md). Un agent
  **neuf, en dossier vide**, qui ne reçoit que son mandat : pas `foyer-persona`, qui lit le registre.
- **Cible** : une **fausse production éphémère**. **Jamais la production.** Si elle ne peut pas être
  montée, la phase est bloquée : on le dit, on ne se rabat pas.
- **Faire** : monter la cible, écrire le mandat, lancer la chasse ; l'AppSec
  ([`../../personas/appsec.md`](../../personas/appsec.md)) rejoue et trie chaque rapport ; les
  failles confirmées repartent en phase C ; détruire la cible.
- **Point irréversible possible** : no-go recommandé → arbitrage ([`../arbitrage.md`](../arbitrage.md)).
- **Sortie** : chaque rapport écarté avec sa raison ou devenu une story ; aucun no-go ouvert ; au
  registre : date, commit testé, limites de la cible, cible détruite.

## Phase L — Livrer (quand tout est vert, sans qu'on le demande)
- **Déclencheur** : **tous les gates bloquants verts sur le head**, gate `deploiement` compris
  ([`../gates/README.md`](../gates/README.md)), et **phase R** close ou sans objet. Le pilote n'attend pas qu'on lui demande de livrer.
- **Rôle** : [`../roles/deployeur-heberge.md`](../roles/deployeur-heberge.md) (persona
  `../../personas/platform-engineer.md`, skill `../../skills/deploiement-heberge-infogere.md`).
  Le rôle choisit lui-même sa séquence : premier déploiement, ou redéploiement.
- **Cible** : lue au bloc « Cible de déploiement » du registre. Remplie : on entre dans la phase
  **sans poser de question**. Absente : le pilote la demande **une fois**
  ([`../parcours.md`](../parcours.md), § Cible de déploiement).
- **Seul arrêt d'un redéploiement** : une **migration de schéma** dans la release (`../arbitrage.md`).
  Un smoke public rouge n'est pas un arrêt : le rôle remet la version précédente et l'écrit.
- **Sortie** : smoke e2e vert contre l'adresse publique, **version en service inscrite au
  registre**. À la première livraison réussie, la porte `exploitation` s'ouvre
  ([`exploitation.md`](exploitation.md), E0) et coexiste avec celle-ci.
- **Hors de cette phase** : un projet livré par un serveur que l'on administre ou par une
  plateforme (`../../skills/convergence-iac.md`) ne passe pas par ce rôle : la phase est alors
  sans objet, et le registre le dit (cible « aucune »).

> La différence avec la porte **release** : ici on part d'un dépôt vide (bootstrap du kit) ;
> là-bas on applique la conception BMAD à un produit **existant** puis on enchaîne le cycle-dev.
