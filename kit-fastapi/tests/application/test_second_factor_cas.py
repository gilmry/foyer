"""Cas d'usage du second facteur (ADR-003) sur doubles : connexion en deux temps, enrôlement,
vérification, codes de récupération, verrouillage partagé, exigence réglable."""
from __future__ import annotations

import pytest

from app.application.identity.fingerprint import fingerprint
from app.application.identity.second_factor import (
    ConfirmSecondFactorEnrolment,
    StartSecondFactorEnrolment,
    VerifySecondFactor,
)
from app.domain.identity import second_factor as sf
from app.domain.identity.current_user import CurrentUser
from app.domain.identity.exceptions import (
    EnrolmentCodeRejectedError,
    EnrolmentNotOpenError,
    InvalidCredentialsError,
    SecondFactorAlreadyActiveError,
    SecondFactorRejectedError,
    SecondFactorUnavailableError,
    TooManyAttemptsError,
)
from app.domain.identity.token import ENROLEMENT, MFA, SESSION
from tests.application.test_identity import KEY, TTL, World
from tests.fakes.fake_identity import (
    FakeRecoveryCodeRepository,
    FakeSecondFactorSecrets,
    FakeSecretBox,
    FakeTokenGenerator,
)


class Monde(World):
    def __init__(self, setting: str = sf.EXIGE) -> None:
        super().__init__()
        self.setting = setting
        self.codes = FakeRecoveryCodeRepository()
        self.box = FakeSecretBox()
        self.secrets = FakeSecondFactorSecrets()

    def qui(self, issued) -> CurrentUser:
        return CurrentUser(account_id=issued.account_id)

    def demarrer(self, issued) -> dict:
        return StartSecondFactorEnrolment(self.accounts, self.factors, self.box, self.secrets,
                                          self.clock).execute(self.qui(issued))

    def confirmer(self, issued, code: str):
        return ConfirmSecondFactorEnrolment(self.accounts, self.factors, self.codes, self.box, self.secrets,
                                            self.tokens, self.attempts, self.generator, self.clock,
                                            self.ids, KEY).execute(self.qui(issued), issued.value, code, TTL)

    def verifier(self, issued, code: str):
        return VerifySecondFactor(self.accounts, self.factors, self.codes, self.box, self.tokens,
                                  self.attempts, self.generator, self.clock, self.ids,
                                  KEY).execute(self.qui(issued), issued.value, code, TTL)

    def code(self, secret_b32: str, decalage: int = 0) -> str:
        return sf.code_totp(sf.secret_lu(secret_b32), sf.pas_de(self.clock.now()) + decalage)

    def enrole(self):
        """Compte enrôlé : rend (secret, codes de récupération, session complète)."""
        self.register()
        partielle = self.log_in()
        enrolement = self.demarrer(partielle)
        codes, session = self.confirmer(partielle, self.code(enrolement["secret"]))
        self.clock.advance(sf.PAS)  # le pas de la confirmation est consommé
        return enrolement["secret"], codes, session


def _type(w: Monde, issued) -> str:
    return w.tokens.by_hash[fingerprint(KEY, issued.value)].kind


# --- Premier temps ---------------------------------------------------------------------------

def test_sous_exige_un_compte_sans_facteur_n_ouvre_qu_une_session_d_enrolement() -> None:  # @security SEC-K37
    w = Monde()
    w.register()
    issued = w.log_in()
    assert issued.step == sf.ETAPE_ENROLEMENT and _type(w, issued) == ENROLEMENT
    assert issued.expires_at == w.clock.now() + sf.SESSION_PARTIELLE
    assert w.resolve(issued.value, SESSION) is None  # elle n'ouvre pas les todos


def test_un_facteur_enrole_est_exige_meme_sous_facultatif() -> None:  # @security SEC-K37
    w = Monde()
    w.enrole()
    w.setting = sf.FACULTATIF
    issued = w.log_in()
    assert issued.step == sf.ETAPE_CODE and _type(w, issued) == MFA
    assert w.resolve(issued.value, SESSION) is None


def test_le_projet_exige_le_facteur_pour_certains_comptes() -> None:  # @security SEC-K37
    w = Monde(sf.FACULTATIF)
    w.register()
    w.register(email="admin@exemple.test")
    w.required_for = lambda compte: compte.email.startswith("admin@")
    assert w.log_in().step == sf.ETAPE_COMPLETE
    assert w.log_in(email="admin@exemple.test").step == sf.ETAPE_ENROLEMENT


def test_suspendu_le_mot_de_passe_suffit_et_le_facteur_reste() -> None:  # @edge SEC-K37
    w = Monde()
    secret, _, _ = w.enrole()
    w.setting = sf.SUSPENDU
    assert w.log_in().step == sf.ETAPE_COMPLETE
    w.setting = sf.EXIGE
    partielle = w.log_in()
    assert partielle.step == sf.ETAPE_CODE
    assert w.verifier(partielle, w.code(secret)).kind == SESSION


def test_un_mot_de_passe_juste_avant_le_code_n_efface_pas_les_echecs() -> None:  # @security SEC-K06
    w = Monde()
    w.enrole()
    for _ in range(4):
        with pytest.raises(InvalidCredentialsError):
            w.log_in(password="mauvais mot de passe")
    w.log_in()
    assert len(w.attempts.rows) == 4  # l'essai juste est retiré, les échecs restent


# --- Enrôlement ------------------------------------------------------------------------------

def test_l_enrolement_rend_le_secret_une_fois_et_le_garde_chiffre() -> None:  # @security SEC-K36
    w = Monde()
    w.register()
    partielle = w.log_in()
    enrolement = w.demarrer(partielle)
    secret = sf.secret_lu(enrolement["secret"])
    attente = w.factors.pending(partielle.account_id)
    assert secret not in attente.secret_chiffre and not attente.actif
    assert enrolement["otpauthUri"].startswith("otpauth://totp/Todo:a@exemple.test?secret=" + enrolement["secret"])
    with pytest.raises(sf.SecretIllisible):  # chiffré lié au compte (donnée associée)
        w.box.dechiffrer(attente.secret_chiffre, attente.cle_id, b"un-autre-compte")


def test_la_confirmation_active_remet_dix_codes_et_ouvre_une_session_neuve() -> None:  # @security SEC-K36
    w = Monde()
    w.register()
    partielle = w.log_in()
    enrolement = w.demarrer(partielle)
    codes, session = w.confirmer(partielle, w.code(enrolement["secret"]))
    assert len(codes) == sf.NB_CODES == len(set(codes))
    assert all(sf.normaliser_code(c) for c in codes)
    assert all(sf.normaliser_code(c) not in str(w.codes.codes) for c in codes)  # empreintes seulement
    assert session.kind == SESSION and session.step == sf.ETAPE_COMPLETE
    assert w.resolve(session.value, SESSION) is not None
    assert w.resolve(partielle.value, ENROLEMENT) is None  # la session partielle est consommée
    assert w.factors.active(partielle.account_id).actif and w.factors.pending(partielle.account_id) is None
    assert w.attempts.rows == []


def test_un_code_faux_a_l_enrolement_est_compte_et_ne_l_active_pas() -> None:  # @negative SEC-K06
    w = Monde()
    w.register()
    partielle = w.log_in()
    enrolement = w.demarrer(partielle)
    with pytest.raises(EnrolmentCodeRejectedError):
        w.confirmer(partielle, w.code(enrolement["secret"], 3))
    assert w.factors.active(partielle.account_id) is None and len(w.attempts.rows) == 1


def test_l_enrolement_echu_ou_jamais_ouvert_est_refuse() -> None:  # @negative
    w = Monde()
    w.register()
    partielle = w.log_in()
    with pytest.raises(EnrolmentNotOpenError):
        w.confirmer(partielle, "123456")
    enrolement = w.demarrer(partielle)
    w.clock.advance(int(sf.ENROLEMENT_TTL.total_seconds()))
    with pytest.raises(EnrolmentNotOpenError):
        w.confirmer(partielle, w.code(enrolement["secret"]))


def test_un_facteur_actif_ne_se_remplace_pas_par_l_enrolement() -> None:  # @security SEC-K36
    w = Monde()
    _, _, session = w.enrole()
    with pytest.raises(SecondFactorAlreadyActiveError):
        w.demarrer(session)


def test_sans_cle_le_second_facteur_est_indisponible() -> None:  # @edge
    w = Monde(sf.SUSPENDU)
    w.register()
    session = w.log_in()
    w.box = None
    with pytest.raises(SecondFactorUnavailableError):
        w.demarrer(session)


# --- Second temps ----------------------------------------------------------------------------

def test_le_bon_code_consomme_la_session_partielle_et_ouvre_la_session() -> None:  # @security SEC-K36
    w = Monde()
    secret, _, _ = w.enrole()
    partielle = w.log_in()
    session = w.verifier(partielle, w.code(secret))
    assert session.kind == SESSION and w.resolve(session.value, SESSION) is not None
    assert w.resolve(partielle.value, MFA) is None
    with pytest.raises(SecondFactorRejectedError):  # la session partielle ne sert qu'une fois
        w.verifier(partielle, w.code(secret, 1))


def test_un_code_deja_accepte_est_refuse_rejeu() -> None:  # @security SEC-K36
    w = Monde()
    secret, _, _ = w.enrole()
    code = w.code(secret)
    w.verifier(w.log_in(), code)
    with pytest.raises(SecondFactorRejectedError):
        w.verifier(w.log_in(), code)
    with pytest.raises(SecondFactorRejectedError):
        w.verifier(w.log_in(), w.code(secret, -1))  # un pas antérieur non plus


def test_un_code_de_recuperation_sert_une_fois() -> None:  # @security SEC-K36
    w = Monde()
    _, codes, _ = w.enrole()
    saisie = codes[0].upper().replace("-", " ")
    assert w.verifier(w.log_in(), saisie).kind == SESSION
    with pytest.raises(SecondFactorRejectedError):
        w.verifier(w.log_in(), codes[0])
    assert w.verifier(w.log_in(), codes[1]).kind == SESSION


def test_les_codes_faux_partagent_le_verrouillage_du_mot_de_passe() -> None:  # @security SEC-K06
    w = Monde()
    secret, _, _ = w.enrole()
    for _ in range(3):
        with pytest.raises(InvalidCredentialsError):
            w.log_in(password="mauvais mot de passe")
    for _ in range(2):
        with pytest.raises(SecondFactorRejectedError):
            w.verifier(w.log_in(), "000000" if w.code(secret) != "000000" else "111111")
    # Le premier temps est lui-même verrouillé désormais : la session partielle vient d'ailleurs.
    with pytest.raises(TooManyAttemptsError) as refus:  # 5 échecs, mot de passe et codes confondus
        w.verifier(_partielle_sans_compter(w), w.code(secret))
    assert refus.value.retry_after == 60


def _partielle_sans_compter(w: Monde):
    """Une session partielle émise hors du verrouillage (le premier temps serait lui-même refusé)."""
    from app.domain.identity.token import AccessToken
    valeur = w.generator.new_token()
    compte = w.accounts.find_by_email("a@exemple.test")
    w.tokens.add(AccessToken(token_hash=fingerprint(KEY, valeur), account_id=compte.id, kind=MFA,
                             created_at=w.clock.now(), expires_at=w.clock.now() + sf.SESSION_PARTIELLE))

    class Emis:
        value = valeur
        account_id = compte.id
    return Emis


def test_un_code_hors_forme_est_un_echec_compte() -> None:  # @negative SEC-K06
    w = Monde()
    w.enrole()
    for saisie in ("", "12345", "x" * 300, "abcd-efgh-jkm0", "\x00" * 6):
        with pytest.raises(SecondFactorRejectedError):
            w.verifier(w.log_in(), saisie)
    assert len(w.attempts.rows) == 5
