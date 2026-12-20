"""Cas d'usage : rétrofit vers les nouveaux standards (ADR-005 §4).

Chiffre, sous la clé de leur propriétaire, les titres clairs hérités. Sans arrêt de service (la
lecture tolère le clair) et rejouable : un titre déjà protégé sous la clé active n'est pas réécrit."""
from __future__ import annotations

from collections.abc import Iterable

from app.domain.protection.protection import ClesOuvertes
from app.domain.protection.todos_proteges import TodosProteges


class ProtegerExistant:
    def __init__(self, todos: TodosProteges) -> None:
        self._todos = todos

    def execute(self, personnes: Iterable[str]) -> tuple[int, int]:
        """Rend (personnes traitées, todos réécrits)."""
        coffre = self._todos.protecteur.coffre
        traitees = reecrits = 0
        for personne in personnes:
            active = coffre.active(personne)
            ouvertes = ClesOuvertes()
            try:
                reecrits += self._todos.reecrire(personne, active.id if active else None, ouvertes)
            finally:
                ouvertes.fermer()
            traitees += 1
        return traitees, reecrits
