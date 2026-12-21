"""Cas d'usage : rétrofit vers les nouveaux standards (ADR-005 §4 et §9).

Chiffre, sous la clé de leur personne, les courriels (avec leur index aveugle) et les titres
clairs hérités. Sans arrêt de service (la lecture tolère le clair) et rejouable : une valeur déjà
protégée sous la clé active n'est pas réécrite."""
from __future__ import annotations

from collections.abc import Iterable
from dataclasses import dataclass

from app.domain.protection.comptes_proteges import ComptesProteges
from app.domain.protection.protection import ClesOuvertes
from app.domain.protection.todos_proteges import TodosProteges


@dataclass(frozen=True)
class Bilan:
    personnes: int
    courriels: int
    titres: int


class ProtegerExistant:
    def __init__(self, todos: TodosProteges, comptes: ComptesProteges) -> None:
        self._todos = todos
        self._comptes = comptes

    def execute(self, personnes: Iterable[str]) -> Bilan:
        coffre = self._todos.protecteur.coffre
        traitees = courriels = titres = 0
        for personne in personnes:
            ouvertes = ClesOuvertes()
            try:
                # Le courriel d'abord : il crée la clé active de la personne s'il n'y en a pas.
                courriels += self._comptes.reecrire(personne, _active(coffre, personne), ouvertes)
                titres += self._todos.reecrire(personne, _active(coffre, personne), ouvertes)
            finally:
                ouvertes.fermer()
            traitees += 1
        return Bilan(traitees, courriels, titres)


def _active(coffre, personne: str):
    active = coffre.active(personne)
    return active.id if active else None
