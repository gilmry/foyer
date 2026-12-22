<!--
  Registre d'état Foyer — SOURCE DE VÉRITÉ PARTAGÉE (PO ↔ dev).
  Copier ce gabarit à la racine du projet (RETROFIT.md / RELEASE.md / PROJET.md).
  Tout agent LE LIT avant d'agir et LE MET À JOUR à chaque étape conclusive.
  Markdown volontairement lisible : le PO (ChatGPT/Qwen) doit le comprendre sans outil.
-->
# État Foyer — <NOM DU PROJET>

- **Porte active** : `nouveau` | `rétrofit` | `release` | `exploitation` | `decommissionnement`  <!-- une porte de construction à la fois ; `exploitation` coexiste avec elle tant que le produit tourne (elle s'ajoute d'elle-même à la première livraison réussie, phase L) ; les demandes `export` vont au bloc « Exports » ; `decommissionnement` ferme les autres (pilote/signaux.md) -->
- **Parcours** : `pilote/journeys/<porte>.md`
- **Archétype** : stateless | stateful | api-first | full-stack  <!-- défaut inféré, cf. defaults.md -->
- **Niveau CyFun® visé** : Basic | Important | Essential  <!-- défaut inféré, cf. defaults.md ; abaissement sous Essential = ADR -->
- **Substrat d'exécution** : runtime local | conteneur (Docker) | …  <!-- sonde 0bis, cf. parcours.md -->
- **Kit d'origine** : kit-<nom> @ <commit Foyer> (AAAA-MM-JJ) | reconstitué | aucun  <!-- écrit en phase B, geste 1 ; réécrit après une mise à jour du kit, gates verts ; ni jeton, ni compte, ni chemin local (pilote/ADR-evolution-des-kits.md) -->
- **Démarré le** : AAAA-MM-JJ
- **Dernière mise à jour** : AAAA-MM-JJ (par : <agent/humain>)

## En-tête machine

<!-- Lu par le portefeuille du cockpit (ADR-007 de kit-actix, point 2) : une clé par ligne, des
     valeurs de forme fermée, « — » tant que rien n'est renseigné. Il résume le reste du registre et
     se met à jour dans le même commit que lui. Jamais de texte libre, de nom ni de secret ici :
     une valeur hors forme est ignorée par le cockpit.
       portes                  liste séparée par des virgules : nouveau, retrofit, release,
                               exploitation, export, decommissionnement
       phase                   l'identifiant de la phase courante (A, B, C, R, L, E1bis, 2…)
       gates-rouges            noms des gates bloquants rouges, séparés par des virgules, ou « aucun »
       rouge-depuis            date du premier de ces rouges
       version                 version en service ; version-precedente : celle du retour arrière
       precedente-sur-serveur  oui | non : la version précédente est-elle encore sur le serveur ?
       budget-erreur           restant | epuise (SLO de la phase E0, skills/fiabilite-sre.md)
       echeance-vulnerabilite  la plus proche échéance de correctif (plan de gestion des vulnérabilités)
       echeance-export         la plus proche échéance d'une demande ouverte du bloc « Exports »
       echeance-destruction    l'échéance de destruction de l'archive légale (bloc « Cycle de vie »)
       kit-origine             « kit-<nom> @ <commit Foyer> », comme la ligne « Kit d'origine » ; le
                               cockpit compare le journal EVOLUTIONS.md du projet à celui du kit
     Les dates en AAAA-MM-JJ. -->

```foyer-etat
portes: —
phase: —
gates-rouges: —
rouge-depuis: —
version: —
version-precedente: —
precedente-sur-serveur: —
budget-erreur: —
echeance-vulnerabilite: —
echeance-export: —
echeance-destruction: —
kit-origine: —
```

## Répartition des rôles

| Rôle | Qui | Depuis |
|---|---|---|
| **PO** (tranche les modalités, valide sur preuve, signe) | <nom> | AAAA-MM-JJ |
| **Dev** (exécute, assemble la preuve, ne tranche jamais) | <nom> + agent | AAAA-MM-JJ |

<!-- Deux chapeaux sur une même personne : la séparation reste ÉCRITE. Un arbitrage se pose en 🔴
     avec sa preuve AVANT d'être tranché, même quand celui qui pose et celui qui tranche sont le même. -->

## Gantt / vagues

- **Gantt** : <chemin du document signé> (signé le AAAA-MM-JJ par <nom>)
- **Vague courante** : <n> · **barrière** : <story habilitante qui doit fermer avant la suivante>
- **Branches ouvertes** : <liste, une par story en cours>
- **Barreau** : Scrum | Nexus | SAFe (ADR <n>)

## Position courante

- **Phase / étape** : <ex. Phase 2 · étape 3 (adaptateurs) · périmètre `X`>
- **Prochaine action attendue** : <une phrase — ce que `/foyer-next` ferait>
- **Rôle à jouer** : `pilote/roles/<rôle>.md`

## Gates (dernier statut)

| Gate | Statut | Quand | Commande |
|---|---|---|---|
| plancher (secrets · SBOM · conteneur · migrations si stateful) | 🟢/🔴/⚪ | | cf. `pilote/gates/README.md` |
| caractérisation (rétrofit) | 🟢/🔴/⚪ | | |
| verify structurel | 🟢/🔴/⚪ | | |
| contrat (anti-drift) | 🟢/🔴/⚪ | | |
| tests 4 couches | 🟢/🔴/⚪ | | |
| E2E (correctness) | 🟢/🔴/⚪ | | |
| deploiement (répétition locale, si hébergement infogéré) | 🟢/🔴/⚪ | | |
| régression visuelle (si D2) | 🟢/🔴/⚪ | | |
| doc vivante (preuve de valeur) | 🟢/🔴/⚪ | | non bloquant |
| jalon (SAST · SCA · qualité) | n findings | | rapport, non bloquant, trié en gate review |

**Dernière gate review** : AAAA-MM-JJ · autoévaluation CyFun : seuils atteints oui / non, n écarts (`skills/conformite.md` §2quater)

## Périmètres / backlog

<!-- rétrofit : un périmètre par ligne ; nouveau/release : une story « Agent IA Ready » par ligne -->

| Périmètre / story | État | Couches vertes | Bascule | Commit / ADR | Tours | Tokens | Wall-clock |
|---|---|---|---|---|---|---|---|
| <ex. periods> | migré | D/A/Ad/C/F1/F2 | n°2 ✅ | `retrofit(periods): …` | <n> | <k> | <h> |

<!-- Télémétrie : relevée à la clôture de chaque story. Sans elle, le CSI n'a rien à recaler et les
     priors [caler] de l'abaque ne se resserrent jamais (gilmry/foyer#10). -->

## Revues des gardiens
<!-- Rôle gardien-de-tags : une ligne par story, classe et moment. `@happy` est au PO :
     sans réponse, la ligne reste « non relu » et se voit à la promotion. -->
| Story | Classe | Moment (fin du rouge / bleu) | Gardien | Verdict | Trouvailles (stories ouvertes) |
|---|---|---|---|---|---|
| | | | | | |

## Cible de déploiement

<!-- Où livrer quand les gates sont verts (phase L des parcours, rôle pilote/roles/deployeur-heberge.md).
     Le pilote demande la cible UNE fois, l'inscrit ici, et ne redemande plus (pilote/parcours.md).
     SÉCURITÉ : ce registre est commité. Ni jeton, ni mot de passe, ni nom de compte ici, pas même
     dans un chemin (/home/<compte>/…) ou dans une adresse qui le contient. Ce qui identifie le
     compte vit dans `.foyer/cible.env`, fichier local IGNORÉ par git (`git check-ignore` le prouve
     avant qu'on y écrive) ; le jeton d'API reste dans le `.env` du projet, ignoré lui aussi. -->

- **Cible** : renseignée le AAAA-MM-JJ (par : <nom>) | aucune, décidé le AAAA-MM-JJ (par : <nom>) | pas encore demandée
- **Hébergeur** : <nom de l'hébergeur et de l'offre>
- **Alias SSH** : `<alias>`  <!-- un alias du ~/.ssh/config du poste, qui ne reprend pas le nom du compte -->
- **Référence du site** : <identifiant du site chez l'hébergeur> | créé par le script
- **Adresse publique** : `https://<adresse>` | voir `.foyer/cible.env` si elle contient le nom du compte
- **Dossier d'instance** : `<instance>`  <!-- le nom seul, sans le chemin du compte -->
- **Compte** : voir `.foyer/cible.env` (local, ignoré par git)  <!-- jamais écrit ici -->
- **Version en service** : <version ou tag> · commit `<sha>` · depuis le AAAA-MM-JJ  <!-- vide tant que rien n'est livré : c'est ce qui aiguille le rôle entre premier déploiement et redéploiement -->
- **Version précédente** : <version ou tag> · commit `<sha>`  <!-- celle que le retour arrière remet -->

### Livraisons

| Le | Version · commit | Migration de schéma ? | Smoke public (un passage) | Issue | Si échec : sa sortie (étape, code de sortie, ligne d'échec) |
|---|---|---|---|---|---|
| AAAA-MM-JJ | <version> · `<sha>` | non / oui (arbitrage ✅ ADR <n>) | 🟢/🔴 | en service / retour arrière vers <version> | |

<!-- Jamais la sortie brute d'un script ou d'un smoke : elle peut porter un secret. L'étape en cause,
     le code de sortie et la ligne d'échec, relue et sans valeur de variable, suffisent ; le détail
     reste sur le poste. -->

## Signaux

<!-- Sources déclarées en E0 : seules elles sont routées (pilote/signaux.md, règle 1). Un signal
     d'une autre source remonte au PO. Jamais le texte du signal s'il porte des données
     personnelles : une référence (numéro d'issue, identifiant d'avis) suffit. -->

- **Sources déclarées** : alertes <…> · avis de sécurité <…> · issues <…> · demandes de droits <…> · gate review <cadence>
- **Instances automatiques** (cockpit, `pilote/signaux.md` règle 5) : non | oui, plafond 1  <!-- plus de 1 seulement si chaque instance travaille sur sa branche -->
- **Personne de garde par persona** : voir le tableau des astreintes du cockpit  <!-- jamais un nom de compte ici -->

| Le | Type | Source | Référence | Porte · phase | Persona · skill | État |
|---|---|---|---|---|---|---|
| AAAA-MM-JJ | <ex. avis de sécurité> | <source déclarée> | <id> | exploitation · E1bis | mainteneur sécurité · correctif-securite | en cours / en attente (rang) / traité |

## Reprises du kit

<!-- Phase K de la porte release, ou E1bis pour un correctif 🔒 (pilote/kit-depuis.sh). Une ligne par
     ligne de sa sortie ; une entrée refusée garde sa raison et ne revient pas. -->

| Le | Depuis → vers (commits Foyer) | Type | Entrée ou fichier | Décision | Raison |
|---|---|---|---|---|---|
| AAAA-MM-JJ | <origine> → <commit> | correctif-kit / cassant / facultatif / socle / socle-projet | <titre ou chemin> | repris / adapté / refusé / sorti du socle (ADR) | <une phrase> |

## Exports

| Ouverte le | Demande | Référence (sans donnée personnelle) | Échéance | Gate `export` | Remis et accusé le |
|---|---|---|---|---|---|
| AAAA-MM-JJ | accès / portabilité / réversibilité / effacement | <id> | AAAA-MM-JJ | 🟢/🔴 | AAAA-MM-JJ |

## Cycle de vie

- **Portes passées** : <ex. nouveau (AAAA-MM-JJ → AAAA-MM-JJ), exploitation depuis AAAA-MM-JJ>
- **Date de fin** : — | AAAA-MM-JJ (arbitrage ✅ ADR <n>)
- **Archive légale** : — | empreinte `<sha256>` · échéance de destruction AAAA-MM-JJ · rappel tenu par <rôle>  <!-- jamais la clé d'archive, jamais le nom de ses détenteurs -->
- **Registre clos le** : —

## Promotions

| Branche | Preuve complète (gate `promotion`) | Minutes d'arbitrage | Diff ouvert ? (pourquoi) | Décision | Le |
|---|---|---|---|---|---|
| <branche> | 🟢/🔴 | <min> | non / oui : <raison> | promue / renvoyée | AAAA-MM-JJ |

<!-- Relevé de l'arbitre de promotion (pilote/roles/arbitre-de-promotion.md). Chaque « oui » dans
     la colonne diff est un échec de la preuve, pas de l'arbitre (gilmry/foyer#7). -->

## Arbitrages

### 🔴 En attente (l'humain doit trancher une MODALITÉ)

<!-- Une entrée par point irréversible atteint. L'agent NE tranche PAS. -->
- **Point** : <ex. bascule n°2 — frontend D2 périmètre `medecins`>
  - **Preuve jointe** : <E2E vert + régression visuelle verte 3 rôles + …>
  - **Question de modalité** : <ex. lance-t-on l'écran îlots maintenant ? quels parcours critiques ? rollback ?>
  - **Options présentées** : <A / B / C>

### ✅ Tranchés

| Point | Décision (modalité) | Par | Le | ADR |
|---|---|---|---|---|
| | | | | |

## Journal (chronologie courte)

- AAAA-MM-JJ — <événement> (commit `…`)
