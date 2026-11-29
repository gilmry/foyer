---
titre: Des agents dans le produit, sans perdre les garanties
resume: L'agent est un adaptateur qui passe par les ports, MCP est le contrat exposé et cloisonné par personne, une bibliothèque native par kit, et un gate agents rejoué sur un modèle simulé.
sources: skills/agents-workflows.md, skills/ADR-agents-workflows.md, skills/enforcement.md, ROADMAP.md
---
# Des agents dans le produit

Le PO l'a décidé le 29 novembre 2026 : les solutions des kits embarquent des agents et des workflows, exposés par des serveurs MCP.

L'outil qui objective, c'est le **gate `agents`**, rejoué sur un **modèle simulé**.

---
## Trois problèmes que l'hexagonale ne règle pas seule

- L'agent **lit du texte écrit par d'autres, et il agit** : c'est l'injection de prompt indirecte (OWASP LLM #1).
- Il **ne répond jamais deux fois pareil**, alors qu'un gate a besoin d'un exit code stable.
- Il **envoie des données à un tiers** : c'est un flux externe, avec une juridiction.

---
## L'agent est un adaptateur

- Il est au même rang que HTTP : il appelle les **cas d'usage par leurs ports**, jamais la base.
- Le domaine ignore qu'il existe.
- Tout ce qu'un agent fait, une requête HTTP de la même personne pourrait le faire.
- Le **modèle est un port** : un modèle simulé, puis le fournisseur choisi par l'arbitrage hybride.

---
## MCP, le contrat exposé

- Les **outils sont des cas d'usage**, avec les mêmes schémas que l'API.
- La session porte le **jeton de la personne** : elle ne voit que ce que cette personne voit.
- Il n'existe **jamais de super-jeton** de service.
- Ni requête libre, ni SQL, ni appel HTTP arbitraire.

---
## Une bibliothèque native par kit

| Kit | Serveur MCP | Agent et workflow |
|---|---|---|
| kit-fastapi | `mcp` | LangChain, LangGraph |
| kit-actix | `rmcp` | `rig` |
| kit-php | `mcp/sdk` | LLPhant |

Chaque kit reste d'un seul langage. Une licence se vérifie dans son dépôt avant adoption.

---
## La grille de veto, appliquée à l'agent

Dans l'ordre : altérité, réversibilité, érosion, coût.

- **Altérité** : l'agent a les droits de la personne, rien de plus. Ce qu'il lit est une donnée. Le premier envoi de données réelles à un fournisseur est un point d'arbitrage.
- **Réversibilité** : aucun geste irréversible n'est donné au modèle. Il le **propose**, la personne le confirme hors du modèle.
- **Érosion** : le modèle est derrière un port, et MCP est un format ouvert : on change de fournisseur sans toucher au domaine.
- **Coût** : les étapes et les jetons sont plafonnés, et un dépassement arrête l'exécution.

---
## Le gate `agents`

Sans réseau, sans jeton, contre le vrai serveur MCP et les vrais cas d'usage :

- le bon outil est appelé, avec des arguments valides ;
- l'agent de A ne lit rien de B ;
- un outil hors liste est refusé ;
- un texte piégé dans une donnée ne déclenche rien ;
- un geste irréversible reste une proposition ;
- aucun secret n'apparaît dans les traces.

---
## Ce que la CI ne prouve pas

- la qualité des réponses d'un vrai modèle ;
- sa robustesse réelle à l'injection ;
- le coût, la latence, la dérive du fournisseur.

On les rejoue **en gate review**, contre le vrai modèle, et on archive les résultats. Sinon, on les écrit **non prouvés**.

---
## Où on en est

- L'ADR et le skill sont écrits (#64).
- kit-fastapi est partiel (#65) : serveur MCP, workflow LangGraph et gate `agents` vert sur modèle simulé. Il reste le transport HTTP et un fournisseur réel.
- Viennent ensuite kit-actix et kit-php (#66).
- La capacité C13 de la roadmap suit l'état réel, kit par kit.
