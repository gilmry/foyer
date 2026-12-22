"""Identité déléguée sur HTTP (ADR-006), sur les DEUX adaptateurs, fournisseur simulé : routes par
mot de passe et du second facteur fermées, retour du fournisseur qui ouvre la session ou renvoie à
l'accueil sans cookie, fin de session chez le fournisseur."""
from __future__ import annotations

import pytest

from app.adapter import factory
from app.adapter.factory import OidcRefused, OidcUnreachable
from app.domain.identity.external_identity import ExternalIdentity
from tests.http.test_hardening import ORIGINE, SECRET, world  # noqa: F401 — la fixture

ISSUER = "https://sso.exemple.test/realms/kit"
SESSION = "__Host-todo_session"


class _Fournisseur:
    def __init__(self) -> None:
        self.issue: Exception | None = None

    def start(self, now) -> str:
        return f"{ISSUER}/auth?state=x"

    def finish(self, code, state, now) -> ExternalIdentity:
        if self.issue is not None:
            raise self.issue
        return ExternalIdentity.of(ISSUER, "sujet-1", "alice@exemple.test")

    def end_session_url(self) -> str:
        return f"{ISSUER}/logout?client_id=todo-kit"


@pytest.fixture
def delegue(world):  # noqa: F811
    client, state, monkeypatch = world
    monkeypatch.setenv("TODO_IDENTITE", "oidc")
    monkeypatch.delenv("TODO_MFA_KEY", raising=False)
    fournisseur = _Fournisseur()
    monkeypatch.setattr(factory, "oidc_start", fournisseur.start)
    monkeypatch.setattr(factory, "oidc_finish", fournisseur.finish)
    monkeypatch.setattr(factory, "oidc_end_session_url", fournisseur.end_session_url)
    return client, state, fournisseur


def test_password_routes_are_closed(delegue) -> None:  # @security SEC-K49
    client, _, _ = delegue
    corps = {"email": "a@exemple.test", "password": SECRET}
    assert client.post("/api/auth/login", json=corps).status_code == 403
    assert client.post("/api/auth/register", json=corps).status_code == 403
    assert client.post("/api/auth/login", content=b"{pas du json", headers={"Content-Type": "application/json"}
                       ).status_code == 403
    assert client.get("/api/auth/config").json() == {"mode": "oidc", "registration": False}


def test_second_factor_is_delegated(delegue) -> None:  # @security SEC-K49
    client, _, _ = delegue
    assert client.get("/api/health").json()["secondFactor"] == "delegue"
    for chemin, corps in (("/api/auth/second-factor/verify", {"code": "123456"}),
                          ("/api/auth/second-factor/enrolment", None),
                          ("/api/auth/second-factor/enrolment/confirm", {"code": "123456"})):
        reponse = client.post(chemin, json=corps, headers=ORIGINE)
        assert reponse.status_code == 403, chemin
        assert reponse.json() == {"error": "Second facteur délégué au fournisseur d'identité."}


def test_callback_opens_a_full_session(delegue) -> None:  # @security SEC-K46
    client, state, _ = delegue
    depart = client.get("/api/auth/oidc/start", follow_redirects=False)
    assert depart.status_code == 303 and depart.headers["location"].startswith(ISSUER)
    retour = client.get("/api/auth/oidc/callback?code=c&state=x", follow_redirects=False)
    assert retour.status_code == 303 and retour.headers["location"] == "/"
    cookie = retour.headers["set-cookie"]
    assert cookie.startswith(f"{SESSION}=") and "httponly" in cookie.lower() and "samesite=strict" in cookie.lower()
    moi = client.get("/api/auth/me").json()
    assert moi["email"] == "alice@exemple.test"
    assert state.accounts.find(moi["id"]).password_hash is None
    fin = client.post("/api/auth/logout", headers=ORIGINE).json()
    assert fin == {"loggedOut": True, "endSessionUrl": f"{ISSUER}/logout?client_id=todo-kit"}
    assert client.get("/api/auth/me").status_code == 401


@pytest.mark.parametrize("issue,lieu", [(OidcRefused("rejoué"), "/#connexion-refusee"),
                                        (OidcUnreachable("injoignable"), "/#connexion-indisponible")])
def test_refused_callback_gives_no_session(delegue, issue, lieu) -> None:  # @security SEC-K46
    client, state, fournisseur = delegue
    fournisseur.issue = issue
    retour = client.get("/api/auth/oidc/callback?code=c&state=x", follow_redirects=False)
    assert retour.status_code == 303 and retour.headers["location"] == lieu
    assert SESSION not in retour.headers.get("set-cookie", "")
    assert state.accounts.by_id == {}


def test_delegated_routes_are_absent_in_internal_mode(world) -> None:  # noqa: F811
    client, _, _ = world
    assert client.get("/api/auth/oidc/start", follow_redirects=False).status_code == 404
    assert client.get("/api/auth/oidc/callback?code=c&state=x", follow_redirects=False).status_code == 404
    assert client.get("/api/auth/config").json() == {"mode": "interne", "registration": True}
    assert client.post("/api/auth/logout", headers=ORIGINE).status_code == 401


def test_unreachable_provider_at_start_gives_503(delegue, monkeypatch) -> None:
    client, _, _ = delegue

    def injoignable(now):
        raise OidcUnreachable("connexion refusée")
    monkeypatch.setattr(factory, "oidc_start", injoignable)
    assert client.get("/api/auth/oidc/start", follow_redirects=False).status_code == 503
