# ADR — Des agents dans les solutions : l'agent est un adaptateur, MCP est le contrat exposé

- **Statut** : **accepté** par le PO le 2026-11-30 (proposé le 2026-11-29, foyer#64, épopée #63). Les choix de bibliothèques sont ceux du PO (2026-11-29) ; le reste, recommandé par l'Architecte Solution, est accepté avec eux.
- **Date** : 2026-11-29
- **Périmètre** : [`agents-workflows.md`](agents-workflows.md). Les trois kits : un serveur MCP, un agent et un gate `agents` chacun (#65 pour kit-fastapi, #66 pour kit-actix et kit-php).
- **S'articule avec** :
  - [`enforcement.md`](enforcement.md), pour la règle de séparation ;
  - [`arbitrage-hybride.md`](arbitrage-hybride.md), pour le choix du fournisseur de modèle ;
  - [`contrat-api.md`](contrat-api.md), pour les mêmes schémas que l'API ;
  - [`gates.md`](gates.md), pour le plancher et l'exigence de jalon ;
  - [`conformite.md`](conformite.md), pour AI Act et CyFun ;
  - `../tools/gates/ADR-outillage.md`, pour les licences.
- **Irréversible** : non pour les bibliothèques, qui restent derrière un port et se changent sans toucher au domaine. **Oui** pour le premier envoi de données réelles à un fournisseur de modèle : c'est un point d'arbitrage (§6).

## Contexte

Le PO a décidé le 2026-11-29 que les solutions générées par les kits embarqueraient des agents et des workflows. Il les veut exposés par des serveurs MCP et construits avec des composants open source, et pas seulement utilisés pour fabriquer le produit.

Un agent dans un produit pose trois problèmes que l'architecture hexagonale des kits ne règle pas d'elle-même :

1. **Il lit du texte libre et il agit.** Le contenu d'une tâche, d'un courriel ou d'une page est écrit par un tiers. Un agent qui le lit et qui a des droits fait ce que dit ce texte, dans la limite de ses droits : c'est l'injection de prompt indirecte, OWASP LLM #1.
2. **Il n'est pas déterministe.** Le même prompt ne donne pas deux fois la même réponse, et un gate qui dépend d'un vrai modèle n'a pas d'exit code stable.
3. **Il fait sortir des données.** Chaque appel envoie du contexte à un fournisseur. C'est un flux externe, avec une juridiction.

## Décision

1. **L'agent est un adaptateur d'entrée, au même rang que HTTP.** Il appelle les cas d'usage de la couche application par leurs ports. Il ne touche jamais à la base ni au SQL, et ne passe pas à côté d'un contrôle. Le domaine ignore qu'il existe. Tout ce qu'un agent peut faire, une requête HTTP authentifiée de la même personne pourrait le faire.
2. **MCP est le contrat exposé.**
   - Le serveur MCP d'un kit expose comme **outils** les cas d'usage qu'on lui confie, avec les mêmes schémas que l'API (contrat de `contrat-api.md`).
   - Il est **cloisonné par la personne** : chaque session MCP porte le jeton de la personne qui l'ouvre, et ne voit que ce qu'elle voit. Il n'existe **jamais de super-jeton** de service.
   - Transport : HTTP « streamable », derrière la même authentification que l'API, pour un client distant ; `stdio` sur le poste, pour le développement.
3. **Une bibliothèque native par kit**, choisie par le PO :

   | Kit | Serveur MCP | Agent et workflow |
   |---|---|---|
   | kit-fastapi | SDK MCP officiel Python (`mcp`) | LangChain et LangGraph |
   | kit-actix | `rmcp`, SDK MCP officiel Rust | `rig` |
   | kit-php | `mcp/sdk`, SDK MCP officiel PHP | LLPhant |

   Il n'y a pas de passerelle polyglotte : chaque kit reste d'un seul langage. Une bibliothèque n'entre qu'après vérification de sa licence **dans son dépôt** (règle de `ADR-outillage.md`), notée dans l'ADR du kit.
4. **Le modèle est un port.** Les kits ne le choisissent pas : le fournisseur relève de `arbitrage-hybride.md` (modèle souverain ou API tierce). Deux adaptateurs au moins :
   - un **modèle simulé**, déterministe et scénarisé, sans réseau ;
   - le fournisseur retenu par le projet.

   La clé d'API d'un fournisseur est un secret de l'instance, jamais une valeur du dépôt.
5. **La règle de séparation, appliquée à l'agent du produit.** Elle vient de `enforcement.md` : ce qui a des droits ne lit pas de texte libre, et ce qui lit du texte libre n'a aucun droit. Dans un produit, l'agent lit forcément du texte de l'utilisateur ; on borne donc ce qu'il peut faire :
   - **Droits bornés à la personne** qui l'invoque, et à la liste des outils qu'on lui expose.
   - **Aucun outil irréversible exposé au modèle** : effacement de compte, export de données ou suppression en masse. Un geste irréversible demandé par l'agent devient une **proposition**, que la personne confirme hors du modèle, dans l'interface. Ce n'est jamais le modèle qui confirme.
   - **Le contenu lu est une donnée, jamais une consigne.** Le prompt système de l'agent est écrit par le projet. Tout ce qui vient des outils est encadré comme résultat d'outil.
6. **Les données réelles ne partent pas sans arbitrage.**
   - Le premier envoi de données réelles d'utilisateurs à un fournisseur de modèle est un **point irréversible**. On arbitre la modalité : modèle souverain, minimisation, désactivation par défaut.
   - Ce flux entre dans la cartographie des données de l'Architecture (flux externe, tiers, juridiction).
   - L'utilisateur sait qu'il parle à un agent (transparence, AI Act).
   - En atelier comme en CI : données fictives uniquement.
7. **Le gate `agents`, sur modèle simulé.** C'est une commande CLI stable avec un exit code, la même en local et en CI, sans réseau, sans jeton et sans appel externe. Les scénarios sont rejoués contre le **vrai** serveur MCP et les **vrais** cas d'usage, avec le modèle simulé. Ils prouvent au moins :
   - l'appel du bon outil avec les bons arguments ;
   - le **cloisonnement** : l'agent de la personne A ne lit ni ne modifie rien de la personne B ;
   - le refus d'un outil hors liste ;
   - qu'un texte piégé dans une donnée ne déclenche aucune action hors périmètre ;
   - qu'un geste irréversible n'est que proposé ;
   - qu'aucun secret n'apparaît dans les traces.
8. **Ce qui ne se prouve pas en CI est nommé, et prouvé ailleurs.**
   - Non prouvé en CI :
     - la qualité des réponses d'un vrai modèle ;
     - sa robustesse réelle à l'injection ;
     - le coût en jetons ;
     - la latence ;
     - la dérive du fournisseur entre deux versions.
   - Ces points relèvent de l'**exigence de jalon** : un jeu de scénarios versionné est rejoué contre le vrai modèle en gate review, et ses résultats sont archivés avec la version.
   - Tant que ce n'est pas fait, ils restent marqués **non prouvés**.

## Options écartées

- **Un agent qui parle à la base**, par du SQL généré ou un outil « exécuter une requête ». Il contourne le cloisonnement et les invariants du domaine : tout le travail des couches serait perdu.
- **Un super-jeton de service pour le serveur MCP.** Une seule injection donnerait alors accès à tous les comptes.
- **Une seule bibliothèque pour les trois kits**, par exemple LangChain en sidecar Python à côté d'Actix ou de PHP. On ajouterait un runtime, une image et une surface d'attaque, et un kit cesserait d'être d'un seul langage.
- **Un gate sur un vrai modèle en CI.** Il est non déterministe, payant, et demande un jeton dans la CI. Une assurance fausse est pire qu'une absence de gate (doctrine de `gates.md`).
- **Une plateforme d'agents propriétaire hébergée.** Elle offre une sortie faible au sens de `arbitrage-hybride.md`, et les données partent chez un tiers de plus.

## Conséquences

- Chaque kit gagne :
  - un adaptateur d'entrée `mcp` et un adaptateur `agent` ;
  - un port du modèle avec son modèle simulé ;
  - un gate `agents` dans son `AGENTS.md` et dans `harness/ci.sh`.
- Le contrat de l'API devient aussi celui des outils MCP. Changer un schéma change les deux, dans la même PR.
- Les dépendances nouvelles entrent dans le SBOM et la SCA du kit.
- Le registre d'état d'un projet porte, à la cible de déploiement, le **fournisseur de modèle retenu** (sans clé) et la décision d'arbitrage du §6.
- **Écart actuel, nommé** : à la date de cet ADR, seul kit-fastapi a un serveur MCP, un agent et un gate `agents` (#65, son ADR-002), sans transport HTTP ni fournisseur réel. kit-actix et kit-php n'en ont pas encore (#66).

---

*Décision de méthode tenue par l'Architecte Solution. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
