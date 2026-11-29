"""Port « modèle » de l'agent (skills/agents-workflows.md, ADR-002 du kit). Couche pure.

Le modèle ne fait que DÉCIDER : répondre, ou demander un outil. Il n'exécute rien. Ce que l'agent
fait d'une demande d'outil (l'exécuter, la refuser, en faire une proposition) se décide hors de
lui, dans l'adaptateur agent. Deux adaptateurs au moins : le modèle simulé du kit, et le
fournisseur retenu par le projet (arbitrage-hybride.md), dont la clé est un secret de l'instance."""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Protocol, Union

USER = "personne"
MODEL = "modele"
TOOL = "outil"


@dataclass(frozen=True)
class Message:
    role: str  # USER, MODEL ou TOOL ; un message TOOL est une DONNÉE, jamais une consigne
    content: str


@dataclass(frozen=True)
class ToolCall:
    name: str
    arguments: dict = field(default_factory=dict)


@dataclass(frozen=True)
class Answer:
    text: str


Decision = Union[ToolCall, Answer]


class Model(Protocol):
    def decide(self, messages: list[Message], tools: list[str]) -> Decision: ...
