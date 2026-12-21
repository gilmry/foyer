"""Adaptateur d'**authentification déléguée** — OpenID Connect (Keycloak, ou tout fournisseur
conforme), activé par `TODO_IDENTITE=oidc` (ADR-006). Même conduite que `src/adapter/oidc.rs` de
kit-actix.

Flux « code d'autorisation » avec **PKCE (S256)**, mené par le serveur : le navigateur ne voit
jamais ni le code échangé, ni le jeton d'identité, ni le secret du client. Au retour, le jeton
d'identité est vérifié ici (signature par la clé publique du fournisseur, algorithmes asymétriques
seulement, émetteur, audience, échéance, nonce) par **joserfc** (BSD-3-Clause, le module JOSE
d'Authlib) ; l'application ne reçoit qu'une `ExternalIdentity` et ouvre sa propre session opaque,
la même qu'en mode interne.

Les demandes en cours (état en empreinte, vérificateur PKCE, nonce) vivent dans la table
`oidc_requests` (migration 0007), lue et écrite ici par psycopg quelle que soit la persistance
choisie : elle n'appartient à aucun port du domaine, comme `schema_migrations`."""
from __future__ import annotations

import base64
import hashlib
import json
import logging
import secrets
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import datetime, timedelta

import psycopg
from joserfc import jwt
from joserfc.errors import JoseError
from joserfc.jwk import KeySet
from joserfc.jws import extract_compact

from app.domain.identity.external_identity import ExternalIdentity, ExternalIdentityRejectedError

log = logging.getLogger("todo")

REQUEST_TTL = timedelta(minutes=10)
"""Durée de vie d'une demande d'authentification en cours."""
JWKS_TTL_S = 600
"""Les clés publiques du fournisseur sont relues au plus toutes les dix minutes, ou tout de suite
si un jeton porte un identifiant de clé inconnu (rotation)."""
ALGORITHMES = ("RS256", "RS384", "RS512", "ES256", "ES384", "PS256")
"""Signatures asymétriques seulement : ni `none`, ni HMAC (qui ferait du secret du client une clé
de signature)."""
DELAI_S = 10


class OidcRequestError(Exception):
    """Demande inconnue, échue ou déjà utilisée, ou paramètres de retour manquants."""


class OidcRejectedError(Exception):
    """Le fournisseur a refusé, ou le jeton d'identité n'a pas passé la vérification."""


class OidcUnavailableError(Exception):
    """Fournisseur injoignable."""


def pkce_challenge(verifier: str) -> str:
    """RFC 7636, S256 : base64url(SHA-256(vérificateur)), sans bourrage."""
    return base64.urlsafe_b64encode(hashlib.sha256(verifier.encode("ascii")).digest()).rstrip(b"=").decode("ascii")


def state_digest(state: str) -> str:
    return hashlib.sha256(state.encode("utf-8")).hexdigest()


class _SansRedirection(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):  # noqa: ANN002, ANN003 — signature d'urllib
        return None


_ouvreur = urllib.request.build_opener(_SansRedirection())


@dataclass(frozen=True)
class OidcConfig:
    issuer: str
    client_id: str
    client_secret: str
    redirect_uri: str
    interne: str = ""

    def vers_interne(self, url: str) -> str:
        """Adresse vue par le serveur : l'émetteur public est remplacé par la base interne."""
        if self.interne and url.startswith(self.issuer):
            return self.interne + url[len(self.issuer):]
        return url


class OidcClient:
    """Client OpenID Connect du processus : la découverte et les clés publiques sont gardées en
    mémoire, derrière un verrou (plusieurs fils)."""

    def __init__(self, cfg: OidcConfig) -> None:
        self.cfg = cfg
        self._verrou = threading.Lock()
        self._decouverte: dict | None = None
        self._cles: tuple[KeySet, float] | None = None

    # --- appels au fournisseur ---

    def _json(self, requete: urllib.request.Request) -> dict:
        try:
            with _ouvreur.open(requete, timeout=DELAI_S) as reponse:
                return json.loads(reponse.read())
        except urllib.error.HTTPError as exc:
            raise OidcRejectedError(f"le fournisseur a répondu {exc.code}") from None
        except (urllib.error.URLError, TimeoutError, OSError, ValueError) as exc:
            raise OidcUnavailableError(type(exc).__name__) from None

    def decouverte(self) -> dict:
        with self._verrou:
            if self._decouverte is not None:
                return self._decouverte
        url = self.cfg.vers_interne(f"{self.cfg.issuer}/.well-known/openid-configuration")
        try:
            d = self._json(urllib.request.Request(url))
        except OidcRejectedError as exc:
            raise OidcUnavailableError(str(exc)) from None
        if str(d.get("issuer", "")).rstrip("/") != self.cfg.issuer:
            raise OidcRejectedError("émetteur annoncé par le fournisseur différent d'OIDC_ISSUER")
        for champ in ("authorization_endpoint", "token_endpoint", "jwks_uri"):
            if not isinstance(d.get(champ), str):
                raise OidcRejectedError(f"découverte sans {champ}")
        with self._verrou:
            self._decouverte = d
        return d

    def _jeu_de_cles(self, d: dict, relire: bool) -> KeySet:
        with self._verrou:
            if not relire and self._cles is not None and time.monotonic() - self._cles[1] < JWKS_TTL_S:
                return self._cles[0]
        try:
            jeu = KeySet.import_key_set(self._json(urllib.request.Request(self.cfg.vers_interne(d["jwks_uri"]))))
        except OidcRejectedError as exc:
            raise OidcUnavailableError(str(exc)) from None
        except (JoseError, ValueError, TypeError, KeyError) as exc:
            raise OidcRejectedError(f"clés publiques illisibles ({type(exc).__name__})") from None
        with self._verrou:
            self._cles = (jeu, time.monotonic())
        return jeu

    # --- le flux ---

    def start(self, conn: psycopg.Connection, now: datetime) -> str:
        """Commence une authentification : enregistre la demande et rend l'adresse du fournisseur
        vers laquelle rediriger le navigateur."""
        d = self.decouverte()
        state, verifier, nonce = (secrets.token_urlsafe(32) for _ in range(3))
        with conn.cursor() as cur:
            cur.execute("DELETE FROM oidc_requests WHERE expires_at <= %s", (now,))
            cur.execute("INSERT INTO oidc_requests (state_digest, code_verifier, nonce, expires_at) "
                        "VALUES (%s, %s, %s, %s)", (state_digest(state), verifier, nonce, now + REQUEST_TTL))
        conn.commit()
        parametres = urllib.parse.urlencode({
            "response_type": "code", "client_id": self.cfg.client_id, "redirect_uri": self.cfg.redirect_uri,
            "scope": "openid email", "state": state, "nonce": nonce,
            "code_challenge": pkce_challenge(verifier), "code_challenge_method": "S256",
        })
        separateur = "&" if "?" in d["authorization_endpoint"] else "?"
        return f"{d['authorization_endpoint']}{separateur}{parametres}"

    def finish(self, conn: psycopg.Connection, code: str, state: str, now: datetime) -> ExternalIdentity:
        """Termine l'authentification au retour du fournisseur. La demande est consommée d'un seul
        geste (`DELETE … RETURNING`) : un retour rejoué, ou deux retours simultanés, n'en admettent
        qu'un."""
        if not code or not state or len(code) > 2048 or len(state) > 128:
            raise OidcRequestError("code ou état absent")
        with conn.cursor() as cur:
            cur.execute("DELETE FROM oidc_requests WHERE state_digest = %s "
                        "RETURNING code_verifier, nonce, expires_at", (state_digest(state),))
            row = cur.fetchone()
        conn.commit()
        if row is None:
            raise OidcRequestError("demande inconnue ou déjà utilisée")
        verifier, nonce, expires_at = row
        if expires_at <= now:
            raise OidcRequestError("demande échue")
        d = self.decouverte()
        corps = urllib.parse.urlencode({"grant_type": "authorization_code", "code": code,
                                        "redirect_uri": self.cfg.redirect_uri,
                                        "code_verifier": verifier}).encode("ascii")
        client = base64.b64encode(f"{urllib.parse.quote(self.cfg.client_id, safe='')}:"
                                  f"{urllib.parse.quote(self.cfg.client_secret, safe='')}".encode()).decode()
        jetons = self._json(urllib.request.Request(
            self.cfg.vers_interne(d["token_endpoint"]), data=corps, method="POST",
            headers={"Content-Type": "application/x-www-form-urlencoded", "Authorization": f"Basic {client}"}))
        id_token = jetons.get("id_token")
        if not isinstance(id_token, str):
            raise OidcRejectedError("réponse sans jeton d'identité")
        claims = self.verifier_jeton(d, id_token, nonce)
        # Un courriel explicitement non vérifié par le fournisseur n'est pas retenu.
        if claims.get("email_verified") is False:
            raise OidcRejectedError("courriel non vérifié par le fournisseur")
        try:
            return ExternalIdentity.of(self.cfg.issuer, str(claims.get("sub", "")), claims.get("email"))
        except ExternalIdentityRejectedError as exc:
            raise OidcRejectedError(str(exc)) from None

    def verifier_jeton(self, d: dict, id_token: str, nonce: str, now: int | None = None) -> dict:
        """Signature (clé publique du fournisseur, algorithme asymétrique), émetteur, audience,
        échéance (30 s de tolérance) et nonce."""
        try:
            entete = extract_compact(id_token.encode("ascii")).headers()
        except (JoseError, ValueError, UnicodeEncodeError) as exc:
            raise OidcRejectedError(f"jeton illisible ({type(exc).__name__})") from None
        if entete.get("alg") not in ALGORITHMES:
            raise OidcRejectedError(f"algorithme refusé : {entete.get('alg')}")
        kid = entete.get("kid")
        jeu = self._jeu_de_cles(d, relire=False)
        if not any(k.kid == kid for k in jeu):
            jeu = self._jeu_de_cles(d, relire=True)
            if not any(k.kid == kid for k in jeu):
                raise OidcRejectedError("clé de signature inconnue")
        try:
            jeton = jwt.decode(id_token, jeu, algorithms=list(ALGORITHMES))
            jwt.JWTClaimsRegistry(
                now=now, leeway=30,
                iss={"essential": True, "value": self.cfg.issuer},
                aud={"essential": True, "value": self.cfg.client_id},
                sub={"essential": True}, exp={"essential": True},
                nonce={"essential": True, "value": nonce},
            ).validate(jeton.claims)
        except (JoseError, ValueError) as exc:
            raise OidcRejectedError(f"jeton d'identité refusé ({type(exc).__name__})") from None
        return dict(jeton.claims)

    def end_session_url(self) -> str | None:
        """Adresse de déconnexion chez le fournisseur (« RP-initiated logout »), si elle existe : le
        front y envoie le navigateur après la révocation de la session locale."""
        try:
            fin = self.decouverte().get("end_session_endpoint")
        except (OidcUnavailableError, OidcRejectedError):
            return None
        if not isinstance(fin, str) or not fin:
            return None
        separateur = "&" if "?" in fin else "?"
        return f"{fin}{separateur}{urllib.parse.urlencode({'client_id': self.cfg.client_id})}"
