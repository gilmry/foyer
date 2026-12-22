"""Cas d'usage du second facteur (ADR-003, contrat commun foyer#46).

- `StartSecondFactorEnrolment` : un secret tiré, rendu UNE fois (secret et lien `otpauth://`),
  gardé chiffré (le compte en donnée associée), inactif jusqu'à la confirmation ; un nouvel
  enrôlement remplace celui qui attendait. Un compte à facteur actif est refusé (409) : le
  remplacer passe par l'opérateur (`python -m app.accounts reset-second-factor`).
- `ConfirmSecondFactorEnrolment` : le premier code juste, dans les dix minutes, active le facteur
  (son pas est consommé) ; dix codes de récupération sont tirés, rendus une fois, gardés sous
  empreinte ; la session présentée est consommée et une session COMPLÈTE neuve est ouverte.
- `VerifySecondFactor` : un code de l'application (fenêtre ±1 pas, pas déjà accepté refusé) ou un
  code de récupération (usage unique) ; la session partielle est consommée (un seul succès, même
  sous des requêtes simultanées) et une session complète neuve est ouverte.

Chaque code faux est un échec du courriel, compté par le MÊME verrouillage que le mot de passe
(`AttemptGuard`), réservé avant la vérification. Toute consommation (pas TOTP, code de
récupération, activation, session partielle) est un geste atomique du port : sous concurrence, un
seul succès."""
from __future__ import annotations

from datetime import timedelta

from app.application.identity.attempt_guard import AttemptGuard, subject_of
from app.application.identity.fingerprint import fingerprint
from app.application.identity.log_in import IssuedToken
from app.domain.identity import second_factor as sf
from app.domain.identity.current_user import CurrentUser
from app.domain.identity.exceptions import (
    EnrolmentCodeRejectedError,
    EnrolmentNotOpenError,
    SecondFactorAlreadyActiveError,
    SecondFactorRejectedError,
    SecondFactorUnavailableError,
)
from app.domain.identity.ports import (
    AccountRepository,
    LoginAttempts,
    RecoveryCodeRepository,
    SecondFactorRepository,
    SecondFactorSecrets,
    SecretBox,
    TokenGenerator,
    TokenRepository,
)
from app.domain.identity.token import SESSION, AccessToken
from app.domain.todo.clock import Clock
from app.domain.todo.id_generator import IdGenerator


def recovery_fingerprint(secret_key: str, code: str) -> str:
    return fingerprint(secret_key, "recuperation:" + code)


class _Session:
    """Ouvre la session complète qui suit le second facteur."""

    _tokens: TokenRepository
    _generator: TokenGenerator
    _key: str

    def _complete(self, account_id: str, now, ttl: timedelta) -> IssuedToken:
        value = self._generator.new_token()
        expires_at = now + ttl
        self._tokens.add(AccessToken(token_hash=fingerprint(self._key, value), account_id=account_id,
                                     kind=SESSION, created_at=now, expires_at=expires_at))
        return IssuedToken(value=value, kind=SESSION, account_id=account_id, expires_at=expires_at)


class StartSecondFactorEnrolment:
    def __init__(self, accounts: AccountRepository, factors: SecondFactorRepository, box: SecretBox | None,
                 secrets: SecondFactorSecrets, clock: Clock) -> None:
        self._accounts, self._factors, self._box = accounts, factors, box
        self._secrets, self._clock = secrets, clock

    def execute(self, who: CurrentUser) -> dict:
        if self._box is None:
            raise SecondFactorUnavailableError()
        account = self._accounts.find(who.id())
        if account is None:
            raise EnrolmentNotOpenError()
        if self._factors.active(account.id) is not None:
            raise SecondFactorAlreadyActiveError()
        secret = self._secrets.secret_totp()
        chiffre, cle_id = self._box.chiffrer(secret, account.id.encode("utf-8"))
        self._factors.open_enrolment(sf.SecondFactor(account_id=account.id, secret_chiffre=chiffre, cle_id=cle_id,
                                                     dernier_pas=None, actif=False, cree_le=self._clock.now()))
        return {"secret": sf.secret_affiche(secret), "otpauthUri": sf.lien_otpauth(secret, account.email)}


class ConfirmSecondFactorEnrolment(_Session):
    def __init__(self, accounts: AccountRepository, factors: SecondFactorRepository,
                 codes: RecoveryCodeRepository, box: SecretBox | None, secrets: SecondFactorSecrets,
                 tokens: TokenRepository, attempts: LoginAttempts, generator: TokenGenerator, clock: Clock,
                 ids: IdGenerator, secret_key: str) -> None:
        self._accounts, self._factors, self._codes, self._box = accounts, factors, codes, box
        self._secrets, self._tokens, self._generator = secrets, tokens, generator
        self._clock, self._key = clock, secret_key
        self._guard = AttemptGuard(attempts, ids)

    def execute(self, who: CurrentUser, presented: str, code: str, ttl: timedelta) -> tuple[list[str], IssuedToken]:
        if self._box is None:
            raise SecondFactorUnavailableError()
        now = self._clock.now()
        account = self._accounts.find(who.id())
        pending = self._factors.pending(who.id())
        if account is None or pending is None or now >= pending.cree_le + sf.ENROLEMENT_TTL:
            raise EnrolmentNotOpenError()
        subject = subject_of(self._key, account.email)
        self._guard.reserve(subject, now)
        try:
            secret = self._box.dechiffrer(pending.secret_chiffre, pending.cle_id, account.id.encode("utf-8"))
        except sf.SecretIllisible:
            secret = None
        step = sf.pas_accepte(secret, code, now, None) if secret is not None else None
        if step is None:
            raise EnrolmentCodeRejectedError()  # l'essai reste compté
        if not self._factors.activate(account.id, step, now - sf.ENROLEMENT_TTL, now):
            raise EnrolmentNotOpenError()  # une confirmation simultanée l'a déjà activé
        if not self._tokens.consume(fingerprint(self._key, presented)):
            raise SecondFactorRejectedError()
        clairs = [self._secrets.code_de_recuperation() for _ in range(sf.NB_CODES)]
        self._codes.replace(account.id, [recovery_fingerprint(self._key, c) for c in clairs])
        self._guard.success(subject)
        return [sf.code_affiche(c) for c in clairs], self._complete(account.id, now, ttl)


class VerifySecondFactor(_Session):
    def __init__(self, accounts: AccountRepository, factors: SecondFactorRepository,
                 codes: RecoveryCodeRepository, box: SecretBox | None, tokens: TokenRepository,
                 attempts: LoginAttempts, generator: TokenGenerator, clock: Clock, ids: IdGenerator,
                 secret_key: str) -> None:
        self._accounts, self._factors, self._codes, self._box = accounts, factors, codes, box
        self._tokens, self._generator, self._clock, self._key = tokens, generator, clock, secret_key
        self._guard = AttemptGuard(attempts, ids)

    def execute(self, who: CurrentUser, partial: str, code: str, ttl: timedelta) -> IssuedToken:
        now = self._clock.now()
        account = self._accounts.find(who.id())
        if account is None:
            raise SecondFactorRejectedError()
        subject = subject_of(self._key, account.email)
        self._guard.reserve(subject, now)
        if not self._accept(account.id, code, now):
            raise SecondFactorRejectedError()  # l'essai reste compté
        if not self._tokens.consume(fingerprint(self._key, partial)):
            raise SecondFactorRejectedError()  # une vérification simultanée l'a déjà consommée
        self._guard.success(subject)
        return self._complete(account.id, now, ttl)

    def _accept(self, account_id: str, code: str, now) -> bool:
        factor = self._factors.active(account_id)
        if factor is None or not isinstance(code, str):
            return False
        if sf.est_code_totp(code):
            if self._box is None:
                raise SecondFactorUnavailableError()
            try:
                secret = self._box.dechiffrer(factor.secret_chiffre, factor.cle_id, account_id.encode("utf-8"))
            except sf.SecretIllisible:
                return False
            step = sf.pas_accepte(secret, code, now, factor.dernier_pas)
            return step is not None and self._factors.accept_step(account_id, step)
        canonique = sf.normaliser_code(code)
        if canonique is None:
            return False
        return self._codes.use(account_id, recovery_fingerprint(self._key, canonique), now)
