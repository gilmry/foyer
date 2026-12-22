"""Cas d'usage : délivrer un jeton porteur (client d'API) depuis une session RÉCENTE.

Contrat commun des kits (foyer#46) : aucune route ne délivre de jeton sur le seul mot de passe. Le
jeton porteur naît d'une session de navigateur complète (mot de passe, puis second facteur s'il est
exigé) ouverte il y a moins de cinq minutes. Un jeton porteur n'en fabrique pas d'autre ; une
session ancienne doit se rouvrir. Seule l'empreinte du jeton est conservée."""
from __future__ import annotations

from datetime import timedelta

from app.application.identity.fingerprint import fingerprint
from app.application.identity.log_in import IssuedToken
from app.domain.identity import rules
from app.domain.identity.exceptions import ReauthenticationRequiredError
from app.domain.identity.ports import TokenGenerator, TokenRepository
from app.domain.identity.token import BEARER, SESSION, AccessToken
from app.domain.todo.clock import Clock


class IssueBearerToken:
    def __init__(self, tokens: TokenRepository, generator: TokenGenerator, clock: Clock,
                 secret_key: str) -> None:
        self._tokens = tokens
        self._generator = generator
        self._clock = clock
        self._key = secret_key

    def execute(self, session_value: str, ttl: timedelta) -> IssuedToken:
        now = self._clock.now()
        session = self._tokens.find(fingerprint(self._key, session_value)) if session_value else None
        if session is None or session.kind != SESSION or session.is_expired(now) \
                or not rules.is_recent(session.created_at, now):
            raise ReauthenticationRequiredError("Reconnexion requise.")
        value = self._generator.new_token()
        expires_at = now + ttl
        self._tokens.add(AccessToken(token_hash=fingerprint(self._key, value), account_id=session.account_id,
                                     kind=BEARER, created_at=now, expires_at=expires_at))
        return IssuedToken(value=value, kind=BEARER, account_id=session.account_id, expires_at=expires_at)
