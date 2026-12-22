"""Cas d'usage : connexion **déléguée** (ADR-006). Le fournisseur OpenID Connect a authentifié la
personne (mot de passe, second facteur selon sa politique) ; l'adaptateur a vérifié son jeton
d'identité. Ici : retrouver le compte par (émetteur, sujet), le créer à la première connexion, et
ouvrir une session COMPLÈTE, la même qu'en mode interne.

Jamais de rattachement par le courriel : un compte interne qui porte le même courriel reste
distinct (prise de compte)."""
from __future__ import annotations

from datetime import timedelta

from app.application.identity.fingerprint import fingerprint
from app.application.identity.log_in import IssuedToken
from app.domain.identity.account import Account
from app.domain.identity.external_identity import (
    ExternalIdentity,
    ExternalIdentityRejectedError,
)
from app.domain.identity.ports import AccountRepository, TokenGenerator, TokenRepository
from app.domain.identity.token import SESSION, AccessToken
from app.domain.todo.clock import Clock
from app.domain.todo.id_generator import IdGenerator


class LogInDelegated:
    def __init__(self, accounts: AccountRepository, tokens: TokenRepository, generator: TokenGenerator,
                 clock: Clock, ids: IdGenerator, secret_key: str) -> None:
        self._accounts = accounts
        self._tokens = tokens
        self._generator = generator
        self._clock = clock
        self._ids = ids
        self._key = secret_key

    def execute(self, identity: ExternalIdentity, ttl: timedelta) -> IssuedToken:
        now = self._clock.now()
        account = self._accounts.find_by_external(identity.issuer, identity.subject)
        if account is None:
            nouveau = Account(id=self._ids.uuid(), email=identity.email, password_hash=None, created_at=now)
            if self._accounts.add_external(nouveau, identity.issuer, identity.subject):
                account = nouveau
            else:  # créé entre-temps par une connexion simultanée du même sujet
                account = self._accounts.find_by_external(identity.issuer, identity.subject)
        if account is None:
            raise ExternalIdentityRejectedError("compte délégué introuvable")
        self._tokens.purge_expired(now)
        value = self._generator.new_token()
        expires_at = now + ttl
        self._tokens.add(AccessToken(token_hash=fingerprint(self._key, value), account_id=account.id,
                                     kind=SESSION, created_at=now, expires_at=expires_at))
        return IssuedToken(value=value, kind=SESSION, account_id=account.id, expires_at=expires_at)
