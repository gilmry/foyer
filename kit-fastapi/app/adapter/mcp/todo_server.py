"""Adaptateur d'entrée MCP : les cas d'usage des tâches, exposés comme outils (SDK MCP officiel).

- Une session MCP porte le jeton de la personne qui l'ouvre. Il est résolu ICI, comme l'API le
  fait, par `ResolveIdentity` ; inconnu, échu ou révoqué, la session ne s'ouvre pas. Il n'existe
  pas de super-jeton : chaque outil s'exécute au nom de cette personne, et ne voit que ses tâches.
- Les outils sont des cas d'usage, avec les règles de l'API. Aucune requête libre, aucun accès à
  la base. Aucun geste irréversible n'est exposé : la suppression reste une proposition, que la
  personne confirme hors du modèle (voir app/adapter/agent/graph.py).
- Le jeton n'est ni journalisé, ni rendu dans un résultat.

Pas de `from __future__ import annotations` : FastMCP lit les annotations des outils pour en tirer
leur schéma, et les veut évaluées."""

from dataclasses import dataclass

from mcp.server.fastmcp import FastMCP

from app.application.identity.resolve_identity import ResolveIdentity
from app.application.todo.create_todo import CreateTodo
from app.application.todo.list_todos import ListTodos
from app.application.todo.toggle_todo import ToggleTodo
from app.domain.identity.ports import TokenRepository
from app.domain.identity.token import BEARER
from app.domain.todo.clock import Clock
from app.domain.todo.id_generator import IdGenerator
from app.domain.todo.repository import TodoRepository

# Les seuls outils du serveur. L'agent en reçoit une liste, qui peut être plus courte.
TOOLS = ("lister_taches", "creer_tache", "basculer_tache")


class SessionRefused(Exception):
    """Jeton absent, inconnu, échu ou révoqué : aucune session MCP."""


@dataclass(frozen=True)
class Ports:
    todos: TodoRepository
    tokens: TokenRepository
    clock: Clock
    ids: IdGenerator
    secret_key: str


def build_server(ports: Ports, bearer_token: str) -> FastMCP:
    caller = ResolveIdentity(ports.tokens, ports.clock, ports.secret_key).execute(bearer_token, BEARER)
    if caller is None:
        raise SessionRefused("jeton refusé")
    server = FastMCP(name="todos", log_level="WARNING")

    @server.tool(name="lister_taches", description="Liste les tâches de la personne.")
    def lister_taches() -> list[dict]:
        return ListTodos(ports.todos).execute(caller)

    @server.tool(name="creer_tache", description="Crée une tâche pour la personne.")
    def creer_tache(titre: str) -> dict:
        return CreateTodo(ports.todos, ports.clock, ports.ids).execute(caller, {"title": titre}).to_view()

    @server.tool(name="basculer_tache", description="Bascule une tâche de la personne (à faire, faite).")
    def basculer_tache(identifiant: str) -> dict:
        return ToggleTodo(ports.todos, ports.clock).execute(caller, identifiant).to_view()

    return server
