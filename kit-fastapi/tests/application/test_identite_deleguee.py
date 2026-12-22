"""Connexion déléguée (ADR-006) avec doubles : compte désigné par (émetteur, sujet), créé à la
première connexion, jamais rattaché par le courriel, jamais ouvert par un mot de passe."""
from __future__ import annotations

from datetime import timedelta

import pytest

from app.application.identity.log_in import LogIn
from app.application.identity.log_in_delegated import LogInDelegated
from app.application.identity.register_account import RegisterAccount
from app.domain.identity import second_factor as sf
from app.domain.identity.exceptions import InvalidCredentialsError
from app.domain.identity.external_identity import (
    ExternalIdentity,
    ExternalIdentityRejectedError,
)
from app.domain.identity.token import SESSION
from tests.fakes.fake_clock import FakeClock
from tests.fakes.fake_id_generator import FakeIdGenerator
from tests.fakes.fake_identity import (
    FakeAccountRepository,
    FakeLoginAttempts,
    FakePasswordHasher,
    FakeSecondFactorRepository,
    FakeTokenGenerator,
    FakeTokenRepository,
)

ISSUER = "https://sso.exemple.test/realms/kit"
KEY = "k" * 32
TTL = timedelta(hours=1)
SECRET = "mot-de-passe-solide"


IDS = FakeIdGenerator()


def _monde():
    accounts, tokens = FakeAccountRepository(), FakeTokenRepository()
    deleguee = LogInDelegated(accounts, tokens, FakeTokenGenerator(), FakeClock(), IDS, KEY)
    return accounts, tokens, deleguee


def test_first_delegated_login_creates_an_account_without_password() -> None:  # @security SEC-K48
    accounts, _tokens, deleguee = _monde()
    issued = deleguee.execute(ExternalIdentity.of(ISSUER, "s1", "Alice@Exemple.test"), TTL)
    compte = accounts.find(issued.account_id)
    assert compte.password_hash is None and compte.email == "alice@exemple.test"
    assert issued.kind == SESSION and issued.step == sf.ETAPE_COMPLETE
    assert deleguee.execute(ExternalIdentity.of(ISSUER, "s1", "alice@exemple.test"), TTL).account_id == compte.id


def test_never_linked_to_an_internal_account_by_email() -> None:  # @security SEC-K48
    accounts, _, deleguee = _monde()
    interne = RegisterAccount(accounts, FakePasswordHasher(), FakeClock(), IDS).execute(
        "alice@exemple.test", SECRET)
    issued = deleguee.execute(ExternalIdentity.of(ISSUER, "s1", "alice@exemple.test"), TTL)
    assert issued.account_id != interne.id
    assert accounts.find_by_email("alice@exemple.test").id == interne.id
    # Même courriel, autre émetteur ou autre sujet : autre compte.
    assert deleguee.execute(ExternalIdentity.of("https://autre.test", "s1", "alice@exemple.test"), TTL).account_id \
        != issued.account_id


def test_a_delegated_account_is_never_opened_by_a_password() -> None:  # @security SEC-K48
    accounts, tokens, deleguee = _monde()
    deleguee.execute(ExternalIdentity.of(ISSUER, "s1", "alice@exemple.test"), TTL)
    # Le double ne trouve pas un compte délégué par le courriel ; même avec un dépôt qui le
    # trouverait, un compte sans mot de passe est refusé comme un compte inconnu.
    accounts.find_by_email = lambda email: next(iter(accounts.by_id.values()))
    # Et un vérificateur qui accepterait tout : le refus tient au cas d'usage, pas à l'adaptateur.
    class VerificateurComplaisant(FakePasswordHasher):
        def verify(self, password_hash, password) -> bool:
            return True
    login = LogIn(accounts, VerificateurComplaisant(), tokens, FakeLoginAttempts(), FakeTokenGenerator(), FakeClock(),
                  FakeIdGenerator(), KEY, factors=FakeSecondFactorRepository(), setting=sf.EXIGE)
    with pytest.raises(InvalidCredentialsError):
        login.execute("alice@exemple.test", SECRET, TTL)


@pytest.mark.parametrize("issuer,subject,email", [
    ("", "s1", "a@exemple.test"), (ISSUER, "", "a@exemple.test"), (ISSUER, "s" * 256, "a@exemple.test"),
    (ISSUER, "s1", None), (ISSUER, "s1", ""), (ISSUER, "s1", "pas-un-courriel"), (ISSUER, "s\x001", "a@exemple.test"),
])
def test_unusable_external_identity_is_refused(issuer, subject, email) -> None:  # @security SEC-K48
    with pytest.raises(ExternalIdentityRejectedError):
        ExternalIdentity.of(issuer, subject, email)
