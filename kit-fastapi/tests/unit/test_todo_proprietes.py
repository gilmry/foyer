"""Tests de propriétés du domaine Todo (Hypothesis, profil `kit` de tests/conftest.py) : les
invariants sont tenus pour TOUT libellé, pas pour quelques exemples."""
from __future__ import annotations

from datetime import UTC, datetime

import pytest
from hypothesis import given
from hypothesis import strategies as st

from app.domain.text import is_storable
from app.domain.todo import rules
from app.domain.todo.exceptions import TodoValidationError
from app.domain.todo.todo import Todo

NOW = datetime(2026, 1, 1, tzinfo=UTC)
# Tout l'Unicode, demi-codets isolés (catégorie Cs) et octet NUL compris : ce que le défaut de
# Hypothesis écarte est justement ce qu'un appelant hostile envoie.
TOUT_TEXTE = st.text(alphabet=st.characters(), max_size=300)
BLANCS = st.text(alphabet=st.sampled_from(" \t\n\r\x0b\x0c  "), max_size=20)


@given(TOUT_TEXTE)
def test_un_libelle_valide_donne_un_todo_qui_tient_ses_invariants(titre: str) -> None:  # @edge
    if rules.validate({"title": titre}):
        return
    todo = Todo("id-1", "compte-a", rules.normalize_title(titre), False, NOW, NOW)
    assert todo.title == todo.title.strip() != ""
    assert len(todo.title) <= rules.TITLE_MAX
    assert is_storable(todo.title)
    assert todo.done is False and todo.owner_id == "compte-a"


@given(BLANCS)
def test_un_libelle_vide_ou_blanc_est_toujours_refuse(titre: str) -> None:  # @negative
    assert rules.validate({"title": titre}) != []
    with pytest.raises(TodoValidationError):
        Todo("id-1", "compte-a", titre, False, NOW, NOW)


@given(TOUT_TEXTE, st.sampled_from(["\x00", "\ud800", "\udfff"]), TOUT_TEXTE)
def test_un_libelle_non_stockable_est_toujours_refuse(avant: str, piege: str, apres: str) -> None:  # @security SEC-K15
    assert rules.validate({"title": avant + piege + apres}) != []


@given(st.integers(min_value=rules.TITLE_MAX + 1, max_value=rules.TITLE_MAX + 400))
def test_un_libelle_trop_long_est_toujours_refuse(longueur: int) -> None:  # @edge
    assert rules.validate({"title": "a" * longueur}) != []


@given(st.text(min_size=1, max_size=40).filter(lambda t: t.strip() and is_storable(t)), st.booleans())
def test_basculer_deux_fois_rend_l_etat_de_depart_sans_toucher_l_original(titre: str, fait: bool) -> None:  # @edge
    todo = Todo("id-1", "compte-a", titre, fait, NOW, NOW)
    assert todo.toggled(NOW).toggled(NOW) == todo
    assert todo.toggled(NOW).done is (not fait) and todo.done is fait


@given(st.text(min_size=1, max_size=40).filter(lambda t: t.strip()), st.text(min_size=1, max_size=20))
def test_la_vue_ne_porte_jamais_le_proprietaire(titre: str, proprietaire: str) -> None:  # @security SEC-K33
    vue = Todo("id-1", proprietaire, titre, False, NOW, NOW).to_view()
    assert "owner_id" not in vue and "ownerId" not in vue
    if proprietaire not in ("id-1", titre, "False"):
        assert proprietaire not in [str(v) for v in vue.values()]
