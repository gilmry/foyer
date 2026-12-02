"""Bornes exactes et contenu des erreurs du domaine. Chaque test ici tue un mutant que le premier
passage de `harness/run-mutation.sh` a vu survivre : un `<=` devenu `<`, une échéance décalée d'un
instant, une erreur vidée de son message."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from app.domain.identity import rules as identite
from app.domain.identity.account import Account
from app.domain.identity.exceptions import AccountValidationError
from app.domain.identity.token import SESSION, AccessToken
from app.domain.todo import rules
from app.domain.todo.exceptions import TodoValidationError
from app.domain.todo.todo import Todo

NOW = datetime(2026, 1, 1, tzinfo=timezone.utc)
MDP = "un mot de passe assez long"


def _courriel(longueur: int) -> str:
    return "a" * (longueur - len("@exemple.org")) + "@exemple.org"


def test_un_jeton_est_expire_a_l_instant_exact_de_son_echeance() -> None:  # @edge @security SEC-K03
    jeton = AccessToken("empreinte", "compte-a", SESSION, NOW, NOW + timedelta(hours=1))
    assert jeton.is_expired(NOW + timedelta(hours=1)) is True
    assert jeton.is_expired(NOW + timedelta(hours=1) - timedelta(microseconds=1)) is False


def test_bornes_exactes_a_la_connexion() -> None:  # @edge @security SEC-K07
    assert identite.acceptable_for_login(_courriel(identite.EMAIL_MAX + 64), "a" * identite.PASSWORD_MAX)
    assert not identite.acceptable_for_login(_courriel(identite.EMAIL_MAX + 65), MDP)
    assert not identite.acceptable_for_login("a@exemple.org", "a" * (identite.PASSWORD_MAX + 1))


def test_bornes_exactes_a_l_inscription() -> None:  # @edge
    assert identite.validate(_courriel(identite.EMAIL_MAX), "a" * identite.PASSWORD_MAX) == []
    assert identite.validate(_courriel(identite.EMAIL_MAX + 1), MDP) != []
    assert identite.validate("a@exemple.org", "a" * (identite.PASSWORD_MAX + 1)) != []


def test_chaque_erreur_de_validation_est_un_message_lisible() -> None:  # @negative
    cas = [rules.validate({"title": "a\x00b"}), rules.validate({"title": ""}),
           rules.validate({"title": "a" * (rules.TITLE_MAX + 1)}),
           identite.validate("a\x00@exemple.org", MDP), identite.validate("pas un courriel", "court")]
    for erreurs in cas:
        assert erreurs and all(isinstance(e, str) and e.strip() for e in erreurs)
    assert len({tuple(e) for e in cas[:3]}) == 3  # trois causes, trois messages distincts


def test_les_exceptions_de_validation_gardent_leurs_erreurs() -> None:  # @negative
    for classe in (TodoValidationError, AccountValidationError):
        erreur = classe(["premier.", "second."])
        assert erreur.errors == ["premier.", "second."]
        assert str(erreur) == "premier. second."


def test_basculer_date_la_modification() -> None:  # @edge
    plus_tard = NOW + timedelta(hours=2)
    bascule = Todo("id-1", "compte-a", "tâche", False, NOW, NOW).toggled(plus_tard)
    assert bascule.updated_at == plus_tard and bascule.created_at == NOW


def test_la_vue_du_compte_n_a_que_l_identifiant_et_le_courriel() -> None:  # @security SEC-K33
    assert Account("id-1", "a@exemple.org", "hachage", NOW).to_view() == {"id": "id-1", "email": "a@exemple.org"}
