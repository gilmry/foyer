"""Cas d'usage : après la restauration d'une sauvegarde du coffre de clés, détruire de nouveau
toute clé que le journal dit détruite (ADR-005 §7) : une personne effacée le reste."""
from __future__ import annotations

from app.domain.protection.protection import CoffreDeCles


class RejouerJournal:
    def __init__(self, coffre: CoffreDeCles) -> None:
        self._coffre = coffre

    def execute(self) -> int:
        return self._coffre.rejouer_journal()
