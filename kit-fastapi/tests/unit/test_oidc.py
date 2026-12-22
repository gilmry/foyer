"""Adaptateur OpenID Connect (ADR-006), sans réseau ni base : fournisseur et connexion simulés."""
from __future__ import annotations

import time
from datetime import UTC, datetime, timedelta

import pytest
from joserfc import jwt
from joserfc.jwk import KeySet, OctKey, RSAKey

from app.adapter.identity import oidc
from app.adapter.identity.oidc import (
    OidcClient,
    OidcConfig,
    OidcRejectedError,
    OidcRequestError,
    pkce_challenge,
    state_digest,
)

ISSUER = "https://sso.exemple.test/realms/kit"
CLIENT = "todo-kit"
NONCE = "nonce-de-la-demande"
DECOUVERTE = {"issuer": ISSUER, "authorization_endpoint": f"{ISSUER}/auth", "token_endpoint": f"{ISSUER}/token",
              "jwks_uri": f"{ISSUER}/certs", "end_session_endpoint": f"{ISSUER}/logout"}


def test_pkce_rfc7636_vector() -> None:  # @security SEC-K46 RFC 7636, annexe B
    assert pkce_challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"


class Fournisseur:
    """Fournisseur simulé : découverte, clés publiques (relues à la demande), échange du code."""

    def __init__(self) -> None:
        self.cle = RSAKey.generate_key(2048, parameters={"kid": "k1"}, private=True)
        self.publiees = [self.cle]
        self.lectures_cles = 0
        self.claims: dict = {}
        self.entete = {"alg": "RS256", "kid": "k1"}
        self.signer_avec = self.cle

    def jeton(self) -> str:
        base = {"iss": ISSUER, "aud": CLIENT, "sub": "sujet-1", "exp": int(time.time()) + 300,
                "nonce": NONCE, "email": "alice@exemple.test", "email_verified": True}
        base.update(self.claims)
        return jwt.encode(self.entete, {k: v for k, v in base.items() if v is not None}, self.signer_avec)

    def __call__(self, requete) -> dict:
        url = requete.full_url
        if url.endswith("/.well-known/openid-configuration"):
            return DECOUVERTE
        if url.endswith("/certs"):
            self.lectures_cles += 1
            return KeySet(self.publiees).as_dict(private=False)
        if url.endswith("/token"):
            assert b"code_verifier=" in requete.data
            return {"id_token": self.jeton()}
        raise AssertionError(url)


@pytest.fixture
def monde(monkeypatch):
    f = Fournisseur()
    client = OidcClient(OidcConfig(ISSUER, CLIENT, "secret-du-client", "https://kit.exemple.test/api/auth/oidc/callback"))
    monkeypatch.setattr(client, "_json", f)
    return client, f


def _verifier(client: OidcClient, f: Fournisseur) -> dict:
    return client.verifier_jeton(DECOUVERTE, f.jeton(), NONCE)


def test_valid_id_token_is_accepted(monde) -> None:  # @security SEC-K47
    client, f = monde
    assert _verifier(client, f)["sub"] == "sujet-1"


@pytest.mark.parametrize("claims", [{"iss": "https://autre.test"}, {"aud": "autre-client"}, {"nonce": "autre"},
                                    {"nonce": None}, {"exp": int(time.time()) - 120}, {"sub": None}])
def test_id_token_with_wrong_claims_is_refused(monde, claims) -> None:  # @security SEC-K47
    client, f = monde
    f.claims = claims
    with pytest.raises(OidcRejectedError):
        _verifier(client, f)


def test_symmetric_or_absent_signature_is_refused(monde) -> None:  # @security SEC-K47
    """HMAC signé avec le secret du client, ou `none` : jamais retenus."""
    client, f = monde
    f.entete, f.signer_avec = {"alg": "HS256", "kid": "k1"}, OctKey.import_key("secret-du-client" * 4)
    with pytest.raises(OidcRejectedError):
        _verifier(client, f)
    import base64
    import json
    entete = base64.urlsafe_b64encode(json.dumps({"alg": "none", "kid": "k1"}).encode()).rstrip(b"=").decode()
    corps = f.jeton().split(".")[1]
    with pytest.raises(OidcRejectedError):
        client.verifier_jeton(DECOUVERTE, f"{entete}.{corps}.", NONCE)


def test_token_signed_by_another_key_is_refused(monde) -> None:  # @security SEC-K47
    client, f = monde
    f.signer_avec = RSAKey.generate_key(2048, parameters={"kid": "k1"}, private=True)
    with pytest.raises(OidcRejectedError):
        _verifier(client, f)


def test_unknown_key_id_rereads_the_keys_once(monde) -> None:  # @security SEC-K47
    """Rotation chez le fournisseur : une clé inconnue fait relire les clés publiques, une fois."""
    client, f = monde
    _verifier(client, f)
    nouvelle = RSAKey.generate_key(2048, parameters={"kid": "k2"}, private=True)
    f.publiees, f.signer_avec, f.entete = [f.cle, nouvelle], nouvelle, {"alg": "RS256", "kid": "k2"}
    assert _verifier(client, f)["sub"] == "sujet-1"
    assert f.lectures_cles == 2
    f.entete = {"alg": "RS256", "kid": "k3"}
    with pytest.raises(OidcRejectedError):
        _verifier(client, f)


class _Curseur:
    def __init__(self, base: dict) -> None:
        self.base, self.ligne = base, None

    def __enter__(self):
        return self

    def __exit__(self, *_) -> None:
        return None

    def execute(self, sql: str, params: tuple) -> None:
        if sql.startswith("INSERT"):
            self.base[params[0]] = params[1:]
        elif sql.startswith("DELETE FROM oidc_requests WHERE state_digest"):
            self.ligne = self.base.pop(params[0], None)  # consommée
        elif sql.startswith("SELECT"):
            self.ligne = self.base.get(params[0])

    def fetchone(self):
        return self.ligne


class _Connexion:
    def __init__(self) -> None:
        self.base: dict = {}

    def cursor(self) -> _Curseur:
        return _Curseur(self.base)

    def commit(self) -> None:
        return None


def _parametres(url: str) -> dict:
    from urllib.parse import parse_qs, urlsplit
    return {k: v[0] for k, v in parse_qs(urlsplit(url).query).items()}


def test_start_then_finish_once(monde) -> None:  # @security SEC-K46
    client, f = monde
    conn, now = _Connexion(), datetime.now(UTC)
    p = _parametres(client.start(conn, now))
    assert p["code_challenge_method"] == "S256" and "code_verifier" not in p
    assert state_digest(p["state"]) in conn.base and p["state"] not in str(conn.base)
    verifier, nonce, _ = conn.base[state_digest(p["state"])]
    assert pkce_challenge(verifier) == p["code_challenge"]
    f.claims = {"nonce": nonce}
    identite = client.finish(conn, "code", p["state"], now)
    assert (identite.issuer, identite.subject, identite.email) == (ISSUER, "sujet-1", "alice@exemple.test")
    with pytest.raises(OidcRequestError):  # retour rejoué : la demande est consommée
        client.finish(conn, "code", p["state"], now)


@pytest.mark.parametrize("code,state", [("", "x"), ("x", ""), ("x", "forge"), ("x" * 3000, "x")])
def test_forged_or_missing_return_is_refused(monde, code, state) -> None:  # @security SEC-K46
    client, _ = monde
    with pytest.raises(OidcRequestError):
        client.finish(_Connexion(), code, state, datetime.now(UTC))


def test_expired_request_is_refused(monde) -> None:  # @security SEC-K46
    client, _ = monde
    conn, now = _Connexion(), datetime.now(UTC)
    p = _parametres(client.start(conn, now))
    with pytest.raises(OidcRequestError):
        client.finish(conn, "code", p["state"], now + oidc.REQUEST_TTL + timedelta(seconds=1))


def test_unverified_email_is_refused(monde) -> None:  # @security SEC-K47
    client, f = monde
    conn, now = _Connexion(), datetime.now(UTC)
    p = _parametres(client.start(conn, now))
    f.claims = {"nonce": conn.base[state_digest(p["state"])][1], "email_verified": False}
    with pytest.raises(OidcRejectedError):
        client.finish(conn, "code", p["state"], now)


def test_end_session_url_names_the_client(monde) -> None:
    client, _ = monde
    assert client.end_session_url() == f"{ISSUER}/logout?client_id={CLIENT}"


def test_internal_base_rewrites_only_the_issuer_prefix() -> None:
    cfg = OidcConfig("http://localhost:8180/realms/kit", "c", "s", "r", "http://keycloak:8080/realms/kit")
    assert cfg.vers_interne("http://localhost:8180/realms/kit/protocol/openid-connect/token") == \
        "http://keycloak:8080/realms/kit/protocol/openid-connect/token"
    assert cfg.vers_interne("https://ailleurs.test/x") == "https://ailleurs.test/x"
