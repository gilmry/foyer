"""Second facteur sur HTTP (ADR-003), sur les DEUX adaptateurs : cookies séparés, session partielle
cantonnée aux routes du second facteur, contrôle d'origine, codes d'erreur, Retry-After."""
from __future__ import annotations

from datetime import datetime, timezone

import pytest

from app.domain.identity import second_factor as sf
from tests.http.test_hardening import ORIGINE, SECRET, world  # noqa: F401 — la fixture

PREAUTH = "__Host-todo_preauth"
SESSION = "__Host-todo_session"


def _code(secret_b32: str, decalage: int = 0) -> str:
    return sf.code_totp(sf.secret_lu(secret_b32), sf.pas_de(datetime.now(timezone.utc)) + decalage)


def _connexion(client, email: str = "a@exemple.test"):
    return client.post("/api/auth/login", json={"email": email, "password": SECRET})


def _enrole(client) -> tuple[str, list[str]]:
    """Inscription, premier temps, enrôlement confirmé ; rend (secret, codes de récupération)."""
    client.post("/api/auth/register", json={"email": "a@exemple.test", "password": SECRET})
    assert _connexion(client).json()["step"] == "enrolement"
    secret = client.post("/api/auth/second-factor/enrolment", headers=ORIGINE).json()["secret"]
    reponse = client.post("/api/auth/second-factor/enrolment/confirm", json={"code": _code(secret)},
                          headers=ORIGINE)
    assert reponse.status_code == 200, reponse.text
    client.cookies.clear()
    return secret, reponse.json()["recoveryCodes"]


@pytest.fixture
def exige(world):  # noqa: F811
    client, state, monkeypatch = world
    monkeypatch.setenv("TODO_SECOND_FACTEUR", "exige")
    return client, state


def test_le_premier_temps_ne_pose_que_le_cookie_partiel(exige) -> None:  # @security SEC-K37
    client, _ = exige
    client.post("/api/auth/register", json={"email": "a@exemple.test", "password": SECRET})
    reponse = _connexion(client)
    assert reponse.status_code == 200 and reponse.json()["step"] == "enrolement"
    assert PREAUTH in client.cookies and SESSION not in client.cookies
    pose = [c for c in reponse.headers.get_list("set-cookie") if c.startswith(PREAUTH)][0].lower()
    assert "httponly" in pose and "secure" in pose and "samesite=strict" in pose and "max-age=600" in pose


def test_la_session_partielle_n_ouvre_ni_les_todos_ni_le_jeton(exige) -> None:  # @security SEC-K37
    client, state = exige
    client.post("/api/auth/register", json={"email": "a@exemple.test", "password": SECRET})
    partielle = _connexion(client).cookies[PREAUTH]
    for verbe, chemin in (("get", "/api/todos"), ("get", "/api/auth/me"), ("post", "/api/auth/token")):
        reponse = client.request(verbe.upper(), chemin, headers=ORIGINE, cookies={SESSION: partielle})
        assert reponse.status_code == 401, f"{chemin} → {reponse.status_code}"
        assert client.request(verbe.upper(), chemin, headers=ORIGINE).status_code == 401
        assert client.request(verbe.upper(), chemin,
                              headers={"Authorization": f"Bearer {partielle}"}).status_code == 401
    assert state.todos.count == 0


def test_la_verification_exige_l_origine(exige) -> None:  # @security SEC-K37
    client, _ = exige
    secret, _ = _enrole(client)
    _connexion(client)
    reponse = client.post("/api/auth/second-factor/verify", json={"code": _code(secret, 1)},
                          headers={"Origin": "https://autre.exemple.test"})
    assert reponse.status_code == 403
    assert client.post("/api/auth/second-factor/verify", json={"code": _code(secret, 1)}).status_code == 403


def test_le_parcours_complet_ouvre_la_session_et_efface_le_cookie_partiel(exige) -> None:  # @security SEC-K36
    client, _ = exige
    secret, codes = _enrole(client)
    assert len(codes) == 10 and all(len(c) == 14 and c.count("-") == 2 for c in codes)
    assert _connexion(client).json()["step"] == "mfa"
    reponse = client.post("/api/auth/second-factor/verify", json={"code": _code(secret, 1)}, headers=ORIGINE)
    assert reponse.status_code == 200 and reponse.json()["email"] == "a@exemple.test"
    assert SESSION in client.cookies and PREAUTH not in client.cookies
    assert client.get("/api/todos").status_code == 200
    assert client.post("/api/auth/token", headers=ORIGINE).status_code == 200


def test_code_faux_401_puis_verrouillage_avec_retry_after(exige) -> None:  # @security SEC-K06
    client, _ = exige
    secret, _ = _enrole(client)
    faux = "000000" if _code(secret, 1) != "000000" else "111111"
    for _ in range(5):
        _connexion(client)
        reponse = client.post("/api/auth/second-factor/verify", json={"code": faux}, headers=ORIGINE)
        assert reponse.status_code == 401 and reponse.json() == {"error": "Code invalide."}
    refus = _connexion(client)
    assert refus.status_code == 429 and 1 <= int(refus.headers["retry-after"]) <= 60


def test_un_code_de_recuperation_ouvre_une_fois(exige) -> None:  # @security SEC-K36
    client, _ = exige
    _, codes = _enrole(client)
    _connexion(client)
    assert client.post("/api/auth/second-factor/verify", json={"code": codes[0]}, headers=ORIGINE).status_code == 200
    client.cookies.clear()
    _connexion(client)
    assert client.post("/api/auth/second-factor/verify", json={"code": codes[0]}, headers=ORIGINE).status_code == 401


def test_enrolement_refuse_sur_facteur_actif_et_code_faux_422(exige) -> None:  # @negative
    client, _ = exige
    secret, _ = _enrole(client)
    _connexion(client)
    client.post("/api/auth/second-factor/verify", json={"code": _code(secret, 1)}, headers=ORIGINE)
    assert client.post("/api/auth/second-factor/enrolment", headers=ORIGINE).status_code == 409
    client.cookies.clear()
    client.post("/api/auth/register", json={"email": "b@exemple.test", "password": SECRET})
    _connexion(client, "b@exemple.test")
    assert client.post("/api/auth/second-factor/enrolment/confirm", json={"code": "123456"},
                       headers=ORIGINE).status_code == 409  # rien d'ouvert
    secret_b = client.post("/api/auth/second-factor/enrolment", headers=ORIGINE).json()["secret"]
    faux = "000000" if _code(secret_b) != "000000" else "111111"
    reponse = client.post("/api/auth/second-factor/enrolment/confirm", json={"code": faux}, headers=ORIGINE)
    assert reponse.status_code == 422 and reponse.json() == {"error": "Code invalide."}


def test_corps_hostile_sur_les_routes_du_second_facteur(exige) -> None:  # @negative
    client, state = exige
    client.post("/api/auth/register", json={"email": "a@exemple.test", "password": SECRET})
    _connexion(client)
    for corps in ({"code": "123456", "autre": 1}, {"code": 123456}, {}, ["123456"]):
        for chemin in ("/api/auth/second-factor/verify", "/api/auth/second-factor/enrolment/confirm"):
            reponse = client.post(chemin, json=corps, headers=ORIGINE)
            assert reponse.status_code in (401, 422), (chemin, corps, reponse.status_code)
    client.cookies.clear()
    for chemin in ("/api/auth/second-factor/verify", "/api/auth/second-factor/enrolment",
                   "/api/auth/second-factor/enrolment/confirm"):
        assert client.post(chemin, json={"code": "x"}, headers=ORIGINE).status_code == 401


def test_la_sante_dit_le_reglage(world) -> None:  # @security SEC-K37
    client, _, monkeypatch = world
    monkeypatch.setenv("TODO_SECOND_FACTEUR", "suspendu")
    assert client.get("/api/health").json() == {"status": "ok", "secondFactor": "suspendu"}
