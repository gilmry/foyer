"""Modèle simulé : déterministe, scénarisé, sans réseau. Il rejoue un script, une décision par
tour ; une étape du script peut lire les messages (pour reprendre un identifiant rendu par un
outil). C'est lui que le gate `agents` emploie : le gate prouve les garde-fous de l'agent, pas la
qualité d'un vrai modèle (ce point reste non prouvé en CI, cf. skills/agents-workflows.md)."""
from __future__ import annotations

from typing import Callable, Union

from app.application.agent.model import Answer, Decision, Message

Step = Union[Decision, Callable[[list[Message]], Decision]]


class SimulatedModel:
    def __init__(self, script: list[Step]) -> None:
        self._script = list(script)
        self.calls = 0
        self.seen_tools: list[list[str]] = []

    def decide(self, messages: list[Message], tools: list[str]) -> Decision:
        self.seen_tools.append(list(tools))
        step = self._script[self.calls] if self.calls < len(self._script) else Answer("fin du script")
        self.calls += 1
        return step(messages) if callable(step) else step
