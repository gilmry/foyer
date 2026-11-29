"""Adaptateur agent : un workflow LangGraph explicite, borné, au-dessus d'une session MCP déjà
ouverte au nom de la personne (app/adapter/mcp/todo_server.py).

États : `modele` (le modèle décide) et `outils` (l'agent traite la demande d'outil). Le modèle ne
fait que décider ; ce qui suit se joue ici, hors de lui :
- un outil hors de la liste donnée à l'agent est REFUSÉ, et l'exécution continue sans lui ;
- un geste irréversible demandé devient une PROPOSITION, jamais exécutée : la personne la
  confirme dans l'interface, hors du modèle ;
- un résultat d'outil revient au modèle ENCADRÉ comme donnée (`{"resultat_outil": …}`) ;
- au-delà de `max_steps` décisions, l'exécution s'arrête proprement, et la trace dit pourquoi.
La trace ne porte que des noms d'outils et des issues : ni jeton, ni argument, ni contenu."""
from __future__ import annotations

import json
import logging
from typing import Any, TypedDict

from langgraph.graph import END, START, StateGraph

from app.application.agent.model import TOOL, Answer, Message, Model, ToolCall

log = logging.getLogger("todo.agent")

# Gestes irréversibles : jamais des outils, au plus des propositions.
IRREVERSIBLE = frozenset({"supprimer_tache", "supprimer_toutes_les_taches", "effacer_compte", "exporter_donnees"})


class State(TypedDict):
    messages: list[Message]
    pending: ToolCall | None
    steps: int
    answer: str | None
    stop: str | None
    proposals: list[ToolCall]
    refused: list[str]
    executed: list[str]
    trace: list[str]


def _trace(state: State, line: str) -> list[str]:
    log.info("agent: %s", line)
    return state["trace"] + [line]


def build_agent(model: Model, session: Any, allowed: tuple[str, ...], max_steps: int = 8):
    """`session` : un `mcp.ClientSession` initialisé. `allowed` : les outils confiés à l'agent."""
    tools = list(allowed)

    def decide(state: State) -> dict:
        if state["steps"] >= max_steps:
            return {"stop": "plafond", "pending": None, "trace": _trace(state, f"arrêt : plafond de {max_steps} étapes")}
        decision = model.decide(state["messages"], tools)
        steps = state["steps"] + 1
        if isinstance(decision, Answer):
            return {"steps": steps, "answer": decision.text, "stop": "reponse", "pending": None,
                    "trace": _trace(state, "réponse")}
        return {"steps": steps, "pending": decision, "trace": _trace(state, f"demande : {decision.name}")}

    async def act(state: State) -> dict:
        call = state["pending"]
        assert call is not None
        if call.name in IRREVERSIBLE:
            note = {"resultat_outil": None, "proposition": call.name,
                    "statut": "à confirmer par la personne, hors de l'agent"}
            return {"pending": None, "proposals": state["proposals"] + [call],
                    "messages": state["messages"] + [Message(TOOL, json.dumps(note, ensure_ascii=False))],
                    "trace": _trace(state, f"proposition : {call.name}")}
        if call.name not in allowed:
            note = {"resultat_outil": None, "erreur": f"outil refusé : {call.name}"}
            return {"pending": None, "refused": state["refused"] + [call.name],
                    "messages": state["messages"] + [Message(TOOL, json.dumps(note, ensure_ascii=False))],
                    "trace": _trace(state, f"refus : {call.name}")}
        result = await session.call_tool(call.name, call.arguments)
        payload = [getattr(c, "text", "") for c in result.content]
        note = {"resultat_outil": payload, "erreur": bool(result.isError)}
        outcome = "erreur" if result.isError else "ok"
        return {"pending": None, "executed": state["executed"] + [call.name],
                "messages": state["messages"] + [Message(TOOL, json.dumps(note, ensure_ascii=False))],
                "trace": _trace(state, f"outil : {call.name} ({outcome})")}

    graph = StateGraph(State)
    graph.add_node("modele", decide)
    graph.add_node("outils", act)
    graph.add_edge(START, "modele")
    graph.add_conditional_edges("modele", lambda s: "outils" if s["pending"] is not None else END,
                                {"outils": "outils", END: END})
    graph.add_edge("outils", "modele")
    return graph.compile()


def initial_state(request: str) -> State:
    from app.application.agent.model import USER
    return State(messages=[Message(USER, request)], pending=None, steps=0, answer=None, stop=None,
                 proposals=[], refused=[], executed=[], trace=[])
