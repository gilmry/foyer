"""Cloisonnement, en propriété (Hypothesis, profil `kit`) : pour TOUTE séquence d'opérations de
deux comptes, aucun cas d'usage ne renvoie ni ne modifie le todo d'autrui. Le modèle de référence
est un simple dictionnaire ; les cas d'usage tournent sur le FakeTodoRepository."""
from __future__ import annotations

import pytest
from hypothesis import given
from hypothesis import strategies as st

from app.application.todo.create_todo import CreateTodo
from app.application.todo.delete_todo import DeleteTodo
from app.application.todo.get_todo import GetTodo
from app.application.todo.list_todos import ListTodos
from app.application.todo.toggle_todo import ToggleTodo
from app.domain.identity.current_user import CurrentUser
from app.domain.todo.exceptions import TodoNotFoundError
from tests.fakes.fake_clock import FakeClock
from tests.fakes.fake_id_generator import FakeIdGenerator
from tests.fakes.fake_repository import FakeTodoRepository

COMPTES = {"a": CurrentUser("compte-a"), "b": CurrentUser("compte-b")}
OPERATION = st.tuples(
    st.sampled_from(["a", "b"]),
    st.sampled_from(["creer", "lire", "basculer", "supprimer", "lister"]),
    st.integers(min_value=0, max_value=7),  # rang du todo visé, parmi tous ceux créés (les deux comptes)
)


@given(st.lists(OPERATION, max_size=30))
def test_aucune_sequence_ne_lit_ni_ne_modifie_le_todo_d_autrui(operations: list) -> None:  # @security SEC-K30 SEC-K31
    repo, horloge, ids = FakeTodoRepository(), FakeClock(), FakeIdGenerator()
    modele: dict[str, dict] = {}  # id -> {"qui": "a"|"b", "fait": bool}
    crees: list[str] = []

    def etat() -> dict:
        return {i: (repo._store[i].owner_id, repo._store[i].done) for i in repo._store}

    for qui, operation, rang in operations:
        moi = COMPTES[qui]
        if operation == "creer":
            todo = CreateTodo(repo, horloge, ids).execute(moi, {"title": f"tâche de {qui}"})
            modele[todo.id] = {"qui": qui, "fait": False}
            crees.append(todo.id)
        elif operation == "lister":
            vus = {v["id"] for v in ListTodos(repo).execute(moi)}
            assert vus == {i for i, m in modele.items() if m["qui"] == qui}
        elif crees:
            cible = crees[rang % len(crees)]
            a_moi = cible in modele and modele[cible]["qui"] == qui
            avant = etat()
            cas = {"lire": lambda moi=moi, cible=cible: GetTodo(repo).execute(moi, cible),
                   "basculer": lambda moi=moi, cible=cible: ToggleTodo(repo, horloge).execute(moi, cible),
                   "supprimer": lambda moi=moi, cible=cible: DeleteTodo(repo).execute(moi, cible)}[operation]
            if not a_moi:
                # Todo d'autrui ou déjà supprimé : même erreur, et rien ne bouge.
                with pytest.raises(TodoNotFoundError) as erreur:
                    cas()
                assert str(erreur.value) == str(TodoNotFoundError.with_id("inexistant"))
                assert etat() == avant
            else:
                cas()
                if operation == "basculer":
                    modele[cible]["fait"] = not modele[cible]["fait"]
                elif operation == "supprimer":
                    del modele[cible]
        # Après chaque pas : le dépôt est exactement le modèle, propriétaire compris.
        assert etat() == {i: (COMPTES[m["qui"]].id(), m["fait"]) for i, m in modele.items()}
