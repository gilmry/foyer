"""Adaptateur de persistance ALTERNATIF : implémente TodoRepository via SQLAlchemy (ORM).

Même port que CqrsTodoRepository (SQL pur). Interchangeable via config (TODO_PERSISTENCE=orm).
SQLAlchemy ne fuit JAMAIS hors de cet adaptateur : le domaine reçoit/retourne des entités Todo pures.

CLOISONNEMENT : chaque requête filtre sur `owner_id`. Pas de `Session.get` ni de `merge` par le
seul identifiant : ils liraient ou écraseraient le todo d'un autre compte. Seconde barrière
(ADR-004) : chaque transaction déclare d'abord son propriétaire (`_proprietaire`) ; la politique de
ligne de la base ne rend et n'accepte que ses lignes, même si une requête oubliait le filtre.
"""
from __future__ import annotations

from sqlalchemy import delete, select, text
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.adapter.orm_models import TodoModel
from app.domain.todo.todo import Todo


class OrmTodoRepository:
    def __init__(self, session: Session) -> None:
        self._s = session

    def _proprietaire(self, owner_id: str) -> None:
        """Le propriétaire de la transaction, lu par la politique de ligne (ADR-004), borné à la
        transaction (`true`) : il disparaît au COMMIT, la session réutilisée ne le garde pas."""
        self._s.execute(text("SELECT set_config('todo.owner_id', :owner, true)"), {"owner": owner_id})

    def _row(self, owner_id: str, todo_id: str) -> TodoModel | None:
        self._proprietaire(owner_id)
        return self._s.scalars(
            select(TodoModel).where(TodoModel.owner_id == owner_id, TodoModel.id == todo_id)
        ).first()

    def find(self, owner_id: str, todo_id: str) -> Todo | None:
        row = self._row(owner_id, todo_id)
        self._s.commit()
        return self._to_domain(row) if row else None

    def find_all(self, owner_id: str) -> list[Todo]:
        self._proprietaire(owner_id)
        rows = self._s.scalars(
            select(TodoModel).where(TodoModel.owner_id == owner_id)
            .order_by(TodoModel.created_at, TodoModel.id)
        ).all()
        self._s.commit()
        return [self._to_domain(r) for r in rows]

    def save(self, owner_id: str, todo: Todo) -> None:
        if todo.owner_id != owner_id:
            raise ValueError("Un todo ne s'enregistre que pour son propriétaire.")
        row = self._row(owner_id, todo.id)
        if row is not None:
            row.title, row.done, row.updated_at = todo.title, todo.done, todo.updated_at
        else:
            # Si l'identifiant existe chez un autre compte (invisible sous la politique de ligne),
            # l'insertion ne fait rien : ni modifié, ni réattribué.
            self._s.execute(insert(TodoModel).values(
                id=todo.id, owner_id=owner_id, title=todo.title, done=todo.done,
                created_at=todo.created_at, updated_at=todo.updated_at,
            ).on_conflict_do_nothing(index_elements=[TodoModel.id]))
        self._s.commit()

    def delete(self, owner_id: str, todo_id: str) -> None:
        self._proprietaire(owner_id)
        self._s.execute(delete(TodoModel).where(TodoModel.owner_id == owner_id, TodoModel.id == todo_id))
        self._s.commit()

    @staticmethod
    def _to_domain(row: TodoModel) -> Todo:
        return Todo(
            id=row.id, owner_id=row.owner_id, title=row.title, done=row.done,
            created_at=row.created_at, updated_at=row.updated_at,
        )
