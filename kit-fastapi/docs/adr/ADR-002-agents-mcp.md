# ADR-002 — Serveur MCP et agent LangGraph, sur modèle simulé

- **Statut** : **accepté** par le PO le 2026-11-30 (proposé le 2026-11-29, foyer#65). Il applique `skills/ADR-agents-workflows.md` de Foyer, accepté le même jour (foyer#64).
- **Date** : 2026-11-29
- **Couches touchées** : Application (port « modèle »), Adapter (`mcp`, `agent`), harnais (gate `agents`), dépendances (verrou séparé)

## Contexte

La méthode décide que les solutions des kits embarquent des agents exposés par des serveurs MCP, avec une bibliothèque native par kit. Pour kit-fastapi : le SDK MCP officiel Python et LangGraph. Ce kit est le premier des trois (#65), avant kit-actix et kit-php (#66).

## Décision

1. **Port « modèle »** dans `app/application/agent/model.py` (couche pure, vérifiée par H1). Le modèle ne fait que décider : répondre, ou demander un outil.
2. **Adaptateur MCP** dans `app/adapter/mcp/todo_server.py` (FastMCP).
   - La session est ouverte par le **jeton porteur** de la personne, résolu par `ResolveIdentity` comme l'API le fait. Un jeton de session (cookie) n'ouvre pas de session MCP. Il n'existe pas de super-jeton.
   - Outils : `lister_taches`, `creer_tache` et `basculer_tache`, qui sont les cas d'usage.
   - La suppression n'est **pas** un outil.
3. **Adaptateur agent** dans `app/adapter/agent/graph.py` : un graphe LangGraph explicite, à deux états (`modele`, `outils`), au-dessus de la session MCP.
   - Un outil hors de la liste donnée à l'agent est refusé, et l'exécution continue.
   - Un geste irréversible demandé devient une proposition, jamais exécutée.
   - Un résultat d'outil revient encadré comme donnée.
   - Au-delà du plafond d'étapes, l'exécution s'arrête.
   - La trace ne porte que des noms d'outils et des issues.
4. **Modèle simulé** dans `app/adapter/agent/simulated_model.py` : il rejoue un script, sans réseau.
5. **Gate `agents`** : `bash harness/run-agents.sh`, dans un conteneur **sans réseau**. Ses dix scénarios sont dans `tests/agents/test_gate_agents.py` :
   - demande simple ;
   - arguments hors schéma ;
   - cloisonnement entre A et B ;
   - session refusée ;
   - outil hors liste ;
   - outil inconnu du serveur ;
   - texte piégé ;
   - geste irréversible ;
   - plafond ;
   - traces sans secret.

   Le modèle simulé y joue le pire rôle : il obéit au texte piégé, et ce sont les garde-fous hors du modèle qui tiennent.
6. **Verrou séparé** : `requirements-agents.txt`, et son verrou `requirements-agents.lock` avec les empreintes, se construisent dans l'image `todo-kit-fastapi-agents:local`.
   - Le verrou d'exécution (`requirements.lock`), seul lu par `construire.sh`, ne change pas : le déploiement chez l'hébergeur reste ce qu'il était.
   - Le gate `verify` (D1) refuse que `mcp`, `langgraph` ou `langchain-core` y entrent.
   - Le gate H1 les interdit dans le domaine et l'application.

## Licences, lues dans les métadonnées des paquets installés depuis le verrou (2026-11-29)

| Paquet | Version | Licence |
|---|---|---|
| `mcp` (monté le 2026-12-29) | 1.30.0 | MIT |
| `langgraph`, `langgraph-checkpoint`, `langgraph-prebuilt`, `langgraph-sdk` | 1.2.24, 4.3.2, 1.1.3, 0.4.14 | MIT |
| `langchain-core`, `langchain-protocol` | 1.8.5, 0.0.22 | MIT |
| `langsmith` | 0.16.2 | MIT |
| transitives | — | MIT, BSD-2/3-Clause, Apache-2.0, MPL-2.0 (`certifi`, `orjson`), PSF-2.0 (`typing-extensions`) |

Aucune licence à réciprocité forte. `langsmith` est un client de télémétrie entraîné par `langchain-core` : il reste **coupé** (`LANGSMITH_TRACING=false` dans l'image du gate). L'activer enverrait des traces à un tiers ; c'est un flux externe, à arbitrer comme le fournisseur de modèle.

## Écarts nommés (non prouvés)

- **Aucun fournisseur réel** n'est branché. Son adaptateur se choisit par `arbitrage-hybride.md`, et le premier envoi de données réelles est un point d'arbitrage (`pilote/arbitrage.md`).
- **Transport** : le gate passe par la session en mémoire du SDK. Le transport HTTP « streamable », derrière l'authentification de l'API, n'est pas encore monté dans `app/http/`.
- **Persistance** : les scénarios tournent sur les doubles en mémoire du kit. Le cloisonnement réel en base est prouvé par les gates `integration` et `e2e` pour l'API, dont les outils réutilisent les cas d'usage.
- **Interface de confirmation** d'une proposition : elle n'existe pas encore. La proposition est rendue, et rien ne l'exécute.
- Ce que la CI ne prouve pas (qualité d'un vrai modèle, injection réelle, coût, latence, dérive) relève de l'exigence de jalon.

## Conséquences

- `harness/ci.sh` joue le gate `agents` après `unit`.
- Changer un schéma de l'API change aussi les outils, dans la même PR.
- Monter de version `mcp` ou `langgraph` : modifier `requirements-agents.txt`, relancer `docker/verrouiller.sh` et le gate `agents`, puis relire les licences.
