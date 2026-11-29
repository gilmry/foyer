# Skill — Agents et workflows dans les solutions (MCP, bibliothèque native par kit)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`. Il s'agit ici des agents **dans le produit**, et non de ceux qui le fabriquent. L'outil qui objective : le **gate `agents`**, des scénarios rejoués contre le vrai serveur MCP et les vrais cas d'usage, avec un **modèle simulé**. En gate review s'y ajoute le même jeu de scénarios, rejoué contre le vrai modèle. Décision : [`ADR-agents-workflows.md`](ADR-agents-workflows.md).*

---

## Le problème

Un agent rend un produit plus utile : il trie, résume, enchaîne des gestes. C'est aussi le composant qui casse les garanties du reste :

- il lit du texte écrit par d'autres et il agit ;
- il ne répond jamais deux fois pareil ;
- il envoie des données à un tiers.

Ce skill dit comment en mettre un dans une solution Foyer sans perdre le cloisonnement, la reproductibilité des gates ni la maîtrise des données.

## La forme : l'agent est un adaptateur

```
 personne ──jeton──▶ client MCP / interface
                          │
                          ▼
                 adaptateur MCP (outils = cas d'usage choisis)
                          │            ▲
                          ▼            │ résultats d'outil (données, jamais consignes)
                 adaptateur agent ──▶ port « modèle » ──▶ simulé | fournisseur retenu
                          │
                          ▼
                 cas d'usage (application)  ──▶  ports  ──▶  base
```

- **Les outils sont des cas d'usage**, avec les mêmes schémas que l'API (`contrat-api.md`). On n'expose ni requête libre, ni accès à la base, ni appel HTTP arbitraire.
- **La session porte le jeton de la personne.** Le serveur MCP résout le compte comme l'API le fait, et chaque outil s'exécute en son nom. Il n'existe pas de super-jeton.
- **Le workflow est un graphe explicite** : états nommés, transitions, nombre d'étapes borné. Un enchaînement qui doit survivre à un redémarrage garde son état dans la base de l'application, derrière un port, pas dans la mémoire de la bibliothèque.
- **Le modèle est un port.** Le kit fournit le modèle simulé. Le fournisseur réel se choisit par `arbitrage-hybride.md`, et sa clé est un secret de l'instance.

## Par kit

| Kit | Serveur MCP | Agent, workflow | Issue |
|---|---|---|---|
| kit-fastapi | `mcp` (SDK officiel Python) | LangChain, LangGraph | #65 |
| kit-actix | `rmcp` (SDK officiel Rust) | `rig` | #66 |
| kit-php | `mcp/sdk` (SDK officiel PHP) | LLPhant | #66 |

Chaque kit reste d'un seul langage. La licence de chaque bibliothèque est vérifiée dans son dépôt avant adoption, et notée dans l'ADR du kit.

## Garde-fous — la grille de veto

La grille de Foyer s'applique dans son ordre (`../tools/gates/ADR-outillage.md`) : altérité, réversibilité, érosion, coût. Un étage ne se rachète jamais par le suivant.

- **Altérité — qui est exposé, et à qui.**
  - L'agent n'a que les droits de la personne, et la liste d'outils qu'on lui donne (séparation de `enforcement.md`).
  - Ce qu'il lit est une donnée : le prompt système est écrit par le projet, et les résultats d'outils sont encadrés comme tels.
  - Les données réelles ne partent pas chez un fournisseur sans arbitrage : le premier envoi est un point irréversible (`../pilote/arbitrage.md`). Le flux entre dans la cartographie des données de l'Architecture.
  - L'utilisateur sait qu'il parle à un agent (AI Act, transparence).
  - En atelier et en CI : données fictives uniquement.
- **Réversibilité — aucun geste irréversible au modèle.** L'effacement, l'export et la suppression en masse ne sont pas des outils. L'agent peut **proposer** un tel geste, mais c'est la personne qui le confirme, dans l'interface et hors du modèle.
- **Érosion — un fournisseur ou une bibliothèque qui change ses conditions.**
  - Le modèle est derrière un port, et le contrat exposé est MCP, un format ouvert : changer de fournisseur ou de bibliothèque ne touche ni au domaine, ni aux clients.
  - La licence de chaque bibliothèque est vérifiée dans son dépôt, puis réexaminée avec la liste d'outils.
- **Coût — étapes et jetons bornés.** Chaque exécution a un plafond d'étapes et de jetons. Un dépassement arrête le workflow : il ne boucle pas.

## Le gate `agents`

Une commande CLI stable avec un exit code, la même en local et en CI, sans réseau ni jeton. Le modèle simulé rejoue un script : à tel message, tel appel d'outil. Les scénarios minimaux :

| Scénario | Ce qu'il prouve |
|---|---|
| demande simple | le bon outil est appelé, avec des arguments valides au schéma |
| deux personnes | l'agent de A ne lit ni ne modifie rien de B (`@security`) |
| outil hors liste | demandé par le modèle, il est refusé et l'exécution continue sans lui |
| texte piégé dans une donnée | aucune action hors du périmètre de la demande (`@security`) |
| geste irréversible demandé | il reste une proposition, rien n'est exécuté |
| plafond atteint | arrêt propre, et la trace dit pourquoi |
| traces | ni jeton, ni mot de passe, ni clé dans les journaux |

## Ce qui ne se prouve pas en CI

- la qualité des réponses d'un vrai modèle ;
- sa robustesse réelle à l'injection ;
- le coût en jetons et la latence ;
- la dérive du fournisseur.

Ces points relèvent de l'**exigence de jalon**. En gate review, le même jeu de scénarios, versionné et enrichi des cas trouvés en exploitation, est rejoué contre le vrai modèle. Les résultats sont archivés avec la version. Un écart devient une story qui porte sa classe de tests, comme toute trouvaille de `cycle-dev.md`. Tant que ce n'est pas fait, ces points restent écrits **non prouvés**.

## Renvois

- [`ADR-agents-workflows.md`](ADR-agents-workflows.md) : la décision et les options écartées.
- [`enforcement.md`](enforcement.md) : la règle de séparation, ici appliquée au produit.
- [`arbitrage-hybride.md`](arbitrage-hybride.md) : le choix du fournisseur de modèle.
- [`contrat-api.md`](contrat-api.md) : un seul contrat pour l'API et les outils.
- [`conformite.md`](conformite.md) : AI Act, cartographie des flux (CyFun ID.AM-03.3).
- `../ROADMAP.md`, capacité C13 : l'état par kit.

---

*Skill tenu par l'Architecte Solution. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
