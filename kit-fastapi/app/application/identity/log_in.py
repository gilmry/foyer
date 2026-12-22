"""Cas d'usage : premier temps de la connexion, courriel et mot de passe (ADR-001, ADR-003).

- « compte inconnu » et « mauvais mot de passe » lèvent la MÊME erreur, après le même travail ;
- verrouillage croissant par courriel (`AttemptGuard`, partagé avec le second facteur), qui tient
  aussi sous des requêtes simultanées (essai réservé, avec son rang, avant toute vérification) ;
- le jeton remis est opaque ; seule son empreinte est conservée, avec son échéance ;
- un mot de passe juste n'ouvre une SESSION que si aucun second facteur n'est à franchir
  (`second_factor.etape_apres_mot_de_passe`) ; sinon il ouvre une session PARTIELLE de dix
  minutes (`mfa` : code attendu ; `enrolement` : facteur à enrôler), qui n'ouvre que les routes du
  second facteur, et les échecs antérieurs du courriel restent comptés ;
- `required_for(account)` : le crochet par lequel un projet exige le facteur pour certains comptes
  (un rôle) quand l'instance le règle `facultatif` ; par défaut, aucun ;
- le jeton porteur naît d'une session récente (`issue_bearer_token.py`), jamais du seul mot de
  passe (foyer#46)."""
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime, timedelta

from app.application.identity.attempt_guard import AttemptGuard, subject_of
from app.application.identity.fingerprint import fingerprint
from app.domain.identity import rules
from app.domain.identity import second_factor as sf
from app.domain.identity.account import Account
from app.domain.identity.exceptions import InvalidCredentialsError
from app.domain.identity.ports import (
    AccountRepository,
    LoginAttempts,
    PasswordHasher,
    SecondFactorRepository,
    TokenGenerator,
    TokenRepository,
)
from app.domain.identity.token import ENROLEMENT, MFA, SESSION, AccessToken
from app.domain.todo.clock import Clock
from app.domain.todo.id_generator import IdGenerator

_KIND_OF_STEP = {sf.ETAPE_COMPLETE: SESSION, sf.ETAPE_CODE: MFA, sf.ETAPE_ENROLEMENT: ENROLEMENT}


def never_required(_: Account) -> bool:
    return False


@dataclass(frozen=True)
class IssuedToken:
    """Seul endroit où la valeur claire du jeton existe : elle part dans la réponse, puis disparaît."""

    value: str
    kind: str
    account_id: str
    expires_at: datetime
    step: str = sf.ETAPE_COMPLETE


class LogIn:
    def __init__(self, accounts: AccountRepository, hasher: PasswordHasher, tokens: TokenRepository,
                 attempts: LoginAttempts, generator: TokenGenerator, clock: Clock, ids: IdGenerator,
                 secret_key: str, *, factors: SecondFactorRepository, setting: str,
                 required_for: Callable[[Account], bool] = never_required) -> None:
        self._accounts = accounts
        self._hasher = hasher
        self._tokens = tokens
        self._guard = AttemptGuard(attempts, ids)
        self._generator = generator
        self._clock = clock
        self._key = secret_key
        self._factors = factors
        self._setting = setting
        self._required_for = required_for

    def execute(self, email: str, password: str, ttl: timedelta) -> IssuedToken:
        # Bornes d'abord : ni hachage ni accès à la base pour une valeur démesurée ou non stockable.
        if not rules.acceptable_for_login(email, password):
            raise InvalidCredentialsError("Identifiants invalides.")
        now = self._clock.now()
        email = rules.normalize_email(email)
        subject = subject_of(self._key, email)
        attempt_id = self._guard.reserve(subject, now)

        account = self._accounts.find_by_email(email)
        if account is None or account.password_hash is None:
            # Compte inconnu, ou compte délégué (ADR-006) : pas de mot de passe à vérifier, même
            # travail et même refus.
            self._hasher.dummy_verify(password)
            valid = False
        else:
            valid = self._hasher.verify(account.password_hash, password)
        if not valid or account is None:
            raise InvalidCredentialsError("Identifiants invalides.")  # l'essai reste compté

        step = sf.etape_apres_mot_de_passe(self._setting, self._factors.active(account.id) is not None,
                                           self._required_for(account))
        if step == sf.ETAPE_COMPLETE:
            self._guard.success(subject)
        else:
            self._guard.release(attempt_id)  # les échecs antérieurs restent : le code doit suivre
            ttl = min(ttl, sf.SESSION_PARTIELLE)
        self._tokens.purge_expired(now)
        value = self._generator.new_token()
        expires_at = now + ttl
        kind = _KIND_OF_STEP[step]
        self._tokens.add(AccessToken(token_hash=fingerprint(self._key, value), account_id=account.id,
                                     kind=kind, created_at=now, expires_at=expires_at))
        return IssuedToken(value=value, kind=kind, account_id=account.id, expires_at=expires_at, step=step)
