"""Tests des cas d'usage d'identité (inscription, connexion, résolution, déconnexion) avec fakes."""
from __future__ import annotations

from datetime import timedelta

import pytest

from app.application.identity.fingerprint import fingerprint
from app.application.identity.issue_bearer_token import IssueBearerToken
from app.application.identity.log_in import LogIn
from app.application.identity.log_out import LogOut
from app.application.identity.register_account import RegisterAccount
from app.application.identity.resolve_identity import ResolveIdentity
from app.domain.identity import rules
from app.domain.identity import second_factor as sf
from app.domain.identity.exceptions import (
    AccountValidationError,
    EmailAlreadyUsedError,
    InvalidCredentialsError,
    ReauthenticationRequiredError,
    RegistrationClosedError,
    TooManyAttemptsError,
)
from app.domain.identity.token import BEARER, SESSION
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

KEY = "clé-de-test-" + "x" * 32
SECRET = "un mot de passe assez long"
TTL = timedelta(hours=1)


class World:
    def __init__(self) -> None:
        self.accounts = FakeAccountRepository()
        self.hasher = FakePasswordHasher()
        self.tokens = FakeTokenRepository()
        self.attempts = FakeLoginAttempts()
        self.clock = FakeClock()
        self.ids = FakeIdGenerator()
        self.factors = FakeSecondFactorRepository()
        # Sans facteur enrôlé, `facultatif` ouvre la session sur le mot de passe : les tests de ce
        # fichier portent sur le premier temps ; le second est dans test_second_factor.py.
        self.setting = sf.FACULTATIF
        self.required_for = lambda account: False
        self.generator = FakeTokenGenerator()  # un seul : deux jetons du monde ne se confondent jamais

    def register(self, email: str = "a@exemple.test", password: str = SECRET, open_: bool = True):
        return RegisterAccount(self.accounts, self.hasher, self.clock, self.ids, open_).execute(email, password)

    def log_in(self, email: str = "a@exemple.test", password: str = SECRET):
        return LogIn(self.accounts, self.hasher, self.tokens, self.attempts, self.generator,
                     self.clock, self.ids, KEY, factors=self.factors, setting=self.setting,
                     required_for=self.required_for).execute(email, password, TTL)

    def bearer(self, session_value: str):
        return IssueBearerToken(self.tokens, self.generator, self.clock, KEY).execute(session_value, TTL)

    def resolve(self, value: str, kind: str = SESSION):
        return ResolveIdentity(self.tokens, self.clock, KEY).execute(value, kind)


def test_register_stores_only_a_hash() -> None:  # @security SEC-K01
    w = World()
    account = w.register(email="  A@Exemple.TEST ")
    assert account.email == "a@exemple.test"
    stored = w.accounts.find(account.id)
    assert SECRET not in stored.password_hash
    assert "password" not in account.to_view() and "password_hash" not in account.to_view()


def test_register_rejects_weak_password_and_bad_email() -> None:  # @negative
    w = World()
    with pytest.raises(AccountValidationError):
        w.register(password="court")
    with pytest.raises(AccountValidationError):
        w.register(email="pas-un-courriel")
    with pytest.raises(AccountValidationError):
        w.register(password="x" * 129)
    assert w.accounts.by_id == {}


def test_register_twice_same_email() -> None:  # @negative
    w = World()
    w.register()
    with pytest.raises(EmailAlreadyUsedError):
        w.register()


def test_register_closed() -> None:  # @security SEC-K09
    w = World()
    with pytest.raises(RegistrationClosedError):
        w.register(open_=False)
    assert w.accounts.by_id == {}


def test_log_in_issues_opaque_token_stored_hashed() -> None:  # @security SEC-K02
    w = World()
    account = w.register()
    issued = w.log_in()
    assert issued.account_id == account.id
    assert issued.value not in w.tokens.by_hash  # la valeur claire n'est pas en base
    assert fingerprint(KEY, issued.value) in w.tokens.by_hash
    assert w.resolve(issued.value).account_id == account.id


def test_unknown_account_and_wrong_password_are_indistinguishable() -> None:  # @security SEC-K05
    w = World()
    w.register()
    with pytest.raises(InvalidCredentialsError) as wrong:
        w.log_in(password="mauvais mot de passe")
    with pytest.raises(InvalidCredentialsError) as unknown:
        w.log_in(email="inconnu@exemple.test")
    assert str(wrong.value) == str(unknown.value)
    assert w.hasher.dummy_calls == 1  # le compte inconnu coûte un hachage, comme l'autre


def test_too_many_attempts_locks_even_the_right_password() -> None:  # @security SEC-K06
    w = World()
    w.register()
    for _ in range(5):
        with pytest.raises(InvalidCredentialsError):
            w.log_in(password="mauvais mot de passe")
    with pytest.raises(TooManyAttemptsError) as refus:
        w.log_in()
    assert refus.value.retry_after == 60
    w.clock.advance(61)  # l'attente est passée
    assert w.log_in().value


def test_le_verrouillage_double_a_chaque_echec_et_plafonne_a_une_heure() -> None:  # @security SEC-K06
    w = World()
    w.register()
    for _ in range(5):
        with pytest.raises(InvalidCredentialsError):
            w.log_in(password="mauvais mot de passe")
    attentes = []
    for _ in range(9):
        with pytest.raises(TooManyAttemptsError) as refus:
            w.log_in(password="mauvais mot de passe")
        attentes.append(refus.value.retry_after)
        w.clock.advance(refus.value.retry_after)
        with pytest.raises(InvalidCredentialsError):
            w.log_in(password="mauvais mot de passe")  # l'attente passée, l'essai compte à nouveau
    assert attentes == [60, 120, 240, 480, 960, 1920, 3600, 3600, 3600]
    assert [rules.lock_duration(n).total_seconds() for n in (0, 4, 5, 6, 11, 50, 10**9)] == \
        [0, 0, 60, 120, 3600, 3600, 3600]


def test_les_echecs_s_oublient_vingt_quatre_heures_apres_le_dernier() -> None:  # @edge SEC-K06
    w = World()
    w.register()
    for _ in range(5):
        with pytest.raises(InvalidCredentialsError):
            w.log_in(password="mauvais mot de passe")
    w.clock.advance(24 * 3600 + 1)
    with pytest.raises(InvalidCredentialsError):
        w.log_in(password="mauvais mot de passe")  # compté seul : pas de verrouillage
    assert len(w.attempts.rows) == 1


def test_successful_log_in_clears_attempts() -> None:  # @edge
    w = World()
    w.register()
    for _ in range(4):
        with pytest.raises(InvalidCredentialsError):
            w.log_in(password="mauvais mot de passe")
    w.log_in()
    assert w.attempts.rows == []


def test_token_kind_is_not_interchangeable() -> None:  # @security SEC-K04
    w = World()
    w.register()
    session = w.log_in()
    assert w.resolve(session.value, BEARER) is None
    assert w.resolve(session.value, SESSION) is not None
    porteur = w.bearer(session.value)
    assert w.resolve(porteur.value, SESSION) is None
    assert w.resolve(porteur.value, BEARER) is not None


def test_expired_or_revoked_token_resolves_to_nothing() -> None:  # @edge SEC-K03
    w = World()
    w.register()
    issued = w.log_in()
    LogOut(w.tokens, KEY).execute(issued.value)
    assert w.resolve(issued.value) is None
    other = w.log_in()
    w.clock.advance(3601)
    assert w.resolve(other.value) is None
    assert w.resolve("") is None and w.resolve("jamais-délivré") is None


def test_oversized_or_unstorable_credentials_are_refused_before_any_hashing() -> None:  # @security SEC-K07
    w = World()
    w.register()
    calls = []
    w.hasher.verify = lambda *a: calls.append(a) or False
    for email, password in (("a@exemple.test", "x" * 129), ("a" * 400 + "@exemple.test", SECRET),
                            ("a@exemple.test", "nul\x00" + SECRET), ("a\x00@exemple.test", SECRET),
                            ("a@exemple.test", "\ud800" + SECRET)):
        with pytest.raises(InvalidCredentialsError):
            w.log_in(email=email, password=password)
    assert calls == [] and w.hasher.dummy_calls == 0 and w.attempts.rows == []


def test_refused_attempt_does_not_extend_the_lockout() -> None:  # @edge
    w = World()
    w.register()
    for _ in range(5):
        with pytest.raises(InvalidCredentialsError):
            w.log_in(password="mauvais mot de passe")
    for _ in range(3):
        with pytest.raises(TooManyAttemptsError):
            w.log_in()
    assert len(w.attempts.rows) == 5


# --- Tests ajoutés après le premier passage de mutation (harness/run-mutation.sh) ---------------

def test_l_empreinte_depend_de_la_valeur_et_de_la_cle() -> None:  # @security SEC-K02
    import hashlib
    import hmac

    attendu = hmac.new(KEY.encode("utf-8"), b"valeur", hashlib.sha256).hexdigest()
    assert fingerprint(KEY, "valeur") == attendu
    assert fingerprint(KEY, "valeur") != fingerprint(KEY, "autre valeur")
    assert fingerprint(KEY, "valeur") != fingerprint(KEY + "x", "valeur")


def test_le_jeton_remis_porte_son_type_son_echeance_et_sa_date() -> None:  # @edge
    w = World()
    w.register()
    issued = w.bearer(w.log_in().value)
    assert issued.kind == BEARER
    assert issued.expires_at == w.clock.now() + TTL
    stored = w.tokens.by_hash[fingerprint(KEY, issued.value)]
    assert (stored.kind, stored.created_at, stored.expires_at) == (BEARER, w.clock.now(), issued.expires_at)


def test_le_verrouillage_d_un_courriel_ne_verrouille_pas_les_autres() -> None:  # @security SEC-K06
    w = World()
    w.register()
    w.register(email="b@exemple.test")
    for _ in range(6):
        with pytest.raises((InvalidCredentialsError, TooManyAttemptsError)):
            w.log_in(password="mauvais mot de passe")
    with pytest.raises(TooManyAttemptsError):
        w.log_in()
    assert w.log_in(email="b@exemple.test").account_id  # l'autre compte n'est pas touché


def test_une_connexion_purge_les_jetons_expires() -> None:  # @edge
    w = World()
    w.register()
    from app.domain.identity.token import AccessToken

    w.tokens.add(AccessToken("empreinte-ancienne", "compte-x", SESSION, w.clock.now(), w.clock.now() + TTL))
    w.clock.advance(int(TTL.total_seconds()))
    w.log_in()
    assert "empreinte-ancienne" not in w.tokens.by_hash
    assert len(w.tokens.by_hash) == 1


def test_compte_inconnu_fait_le_meme_travail_de_hachage_sur_le_mot_de_passe_recu() -> None:  # @security SEC-K05
    w = World()
    with pytest.raises(InvalidCredentialsError):
        w.log_in(email="inconnu@exemple.test", password="un essai quelconque")
    assert w.hasher.dummy_passwords == ["un essai quelconque"]


def test_le_compte_cree_est_date_et_l_inscription_est_ouverte_par_defaut() -> None:  # @happy
    w = World()
    account = RegisterAccount(w.accounts, w.hasher, w.clock, w.ids).execute("c@exemple.test", SECRET)
    assert account.created_at == w.clock.now()


def test_la_deconnexion_repond_logged_out() -> None:  # @happy
    w = World()
    w.register()
    issued = w.log_in()
    assert LogOut(w.tokens, KEY).execute(issued.value) == {"loggedOut": True}
    assert w.resolve(issued.value) is None


# --- Jeton porteur : depuis une session récente seulement (foyer#46) ----------------------------

def test_la_connexion_n_ouvre_qu_une_session_jamais_un_jeton_porteur() -> None:  # @security SEC-K35
    w = World()
    w.register()
    assert w.log_in().kind == SESSION
    assert {t.kind for t in w.tokens.by_hash.values()} == {SESSION}


def test_le_jeton_porteur_nait_d_une_session_de_moins_de_cinq_minutes() -> None:  # @security SEC-K35
    w = World()
    w.register()
    session = w.log_in()
    w.clock.advance(5 * 60)
    assert w.bearer(session.value).account_id == session.account_id  # la borne est incluse
    w.clock.advance(1)
    with pytest.raises(ReauthenticationRequiredError):
        w.bearer(session.value)


def test_un_jeton_porteur_ne_fabrique_pas_de_jeton_porteur() -> None:  # @security SEC-K35
    w = World()
    w.register()
    porteur = w.bearer(w.log_in().value)
    for valeur in (porteur.value, "", "jamais-délivré"):
        with pytest.raises(ReauthenticationRequiredError):
            w.bearer(valeur)


def test_une_session_revoquee_ou_echue_ne_delivre_rien() -> None:  # @negative
    w = World()
    w.register()
    session = w.log_in()
    LogOut(w.tokens, KEY).execute(session.value)
    with pytest.raises(ReauthenticationRequiredError):
        w.bearer(session.value)
    nombre = len(w.tokens.by_hash)
    assert nombre == 0
