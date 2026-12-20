"""Dépôt des todos **protégé** (ADR-005) : un décorateur du port `TodoRepository`, Python pur.

Le titre est le champ personnel du todo : il est chiffré sous la clé de son propriétaire avant
d'atteindre l'adaptateur de persistance (CQRS ou ORM, inchangés), et dévoilé à la lecture. Un todo
dont la clé a été détruite **n'existe plus** : il n'est ni rendu, ni trouvé. Le contexte du
chiffré (`todo:<id>:title`) le lie à sa ligne : recopié sur un autre todo, il ne s'ouvre pas."""
from __future__ import annotations

from dataclasses import replace

from app.domain.todo.repository import TodoRepository
from app.domain.todo.todo import Todo

from .protection import CleId, ClesOuvertes, Protecteur


def contexte_du_titre(todo_id: str) -> str:
    return f"todo:{todo_id}:title"


class TodosProteges:
    """Implémente `TodoRepository` au-dessus d'un autre dépôt et d'un `Protecteur`."""

    def __init__(self, depot: TodoRepository, protecteur: Protecteur) -> None:
        self.depot = depot
        self.protecteur = protecteur

    def _devoiler(self, owner_id: str, todo: Todo, ouvertes: ClesOuvertes) -> Todo | None:
        titre = self.protecteur.devoiler(owner_id, contexte_du_titre(todo.id), todo.title, ouvertes)
        return None if titre is None else replace(todo, title=titre)

    def find(self, owner_id: str, todo_id: str) -> Todo | None:
        stocke = self.depot.find(owner_id, todo_id)
        if stocke is None:
            return None
        ouvertes = ClesOuvertes()
        try:
            return self._devoiler(owner_id, stocke, ouvertes)
        finally:
            ouvertes.fermer()

    def find_all(self, owner_id: str) -> list[Todo]:
        ouvertes = ClesOuvertes()
        try:
            vus = (self._devoiler(owner_id, t, ouvertes) for t in self.depot.find_all(owner_id))
            return [t for t in vus if t is not None]
        finally:
            ouvertes.fermer()

    def save(self, owner_id: str, todo: Todo) -> None:
        ouvertes = ClesOuvertes()
        try:
            titre = self.protecteur.proteger(owner_id, contexte_du_titre(todo.id), todo.title, ouvertes)
        finally:
            ouvertes.fermer()
        self.depot.save(owner_id, replace(todo, title=titre))

    def delete(self, owner_id: str, todo_id: str) -> None:
        self.depot.delete(owner_id, todo_id)

    def reecrire(self, owner_id: str, active: CleId | None, ouvertes: ClesOuvertes) -> int:
        """Réécrit sous la clé active les titres clairs hérités ou chiffrés sous une autre clé
        (rétrofit, renouvellement) ; rend leur nombre. Un titre dont la clé est détruite reste tel
        quel : il n'y a plus rien à réécrire."""
        n = 0
        for stocke in self.depot.find_all(owner_id):
            if not self.protecteur.a_reecrire(stocke.title, active):
                continue
            todo = self._devoiler(owner_id, stocke, ouvertes)
            if todo is None:
                continue
            titre = self.protecteur.proteger(owner_id, contexte_du_titre(todo.id), todo.title, ouvertes)
            self.depot.save(owner_id, replace(todo, title=titre))
            n += 1
        return n
