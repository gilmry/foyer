"""Règles pures du second facteur (ADR-003) : vecteurs officiels de la RFC 6238, fenêtre, rejeu,
codes de récupération, lien otpauth, étape qui suit le mot de passe."""
from __future__ import annotations

from datetime import datetime, timezone

import pytest

from app.domain.identity import second_factor as sf

# RFC 6238, annexe B : secret ASCII « 12345678901234567890 » (SHA-1), 8 chiffres.
RFC_SECRET = b"12345678901234567890"
RFC_VECTEURS = [
    (59, "94287082"),
    (1111111109, "07081804"),
    (1111111111, "14050471"),
    (1234567890, "89005924"),
    (2000000000, "69279037"),
    (20000000000, "65353130"),
]


def _instant(secondes: int) -> datetime:
    return datetime.fromtimestamp(secondes, tz=timezone.utc)


@pytest.mark.parametrize(("secondes", "attendu"), RFC_VECTEURS)
def test_vecteurs_officiels_de_la_rfc_6238(secondes: int, attendu: str) -> None:  # @security SEC-K36
    assert sf.code_totp(RFC_SECRET, sf.pas_de(_instant(secondes)), chiffres=8) == attendu
    assert sf.code_totp(RFC_SECRET, sf.pas_de(_instant(secondes))) == attendu[-6:]


def test_fenetre_d_un_pas_de_part_et_d_autre() -> None:  # @security SEC-K36
    maintenant = _instant(1_700_000_000)
    pas = sf.pas_de(maintenant)
    for decalage in (-1, 0, 1):
        assert sf.pas_accepte(RFC_SECRET, sf.code_totp(RFC_SECRET, pas + decalage), maintenant, None) == pas + decalage
    for decalage in (-2, 2):
        assert sf.pas_accepte(RFC_SECRET, sf.code_totp(RFC_SECRET, pas + decalage), maintenant, None) is None


def test_un_pas_deja_accepte_ou_anterieur_est_refuse() -> None:  # @security SEC-K36
    maintenant = _instant(1_700_000_000)
    pas = sf.pas_de(maintenant)
    code = sf.code_totp(RFC_SECRET, pas)
    assert sf.pas_accepte(RFC_SECRET, code, maintenant, pas - 1) == pas
    assert sf.pas_accepte(RFC_SECRET, code, maintenant, pas) is None
    assert sf.pas_accepte(RFC_SECRET, code, maintenant, pas + 1) is None


def test_un_code_hors_forme_est_refuse_sans_calcul() -> None:  # @negative
    maintenant = _instant(1_700_000_000)
    for code in ("", "12345", "1234567", "12a456", "１２３４５６", None, 123456):
        assert sf.pas_accepte(RFC_SECRET, code, maintenant, None) is None
    with pytest.raises(ValueError):
        sf.pas_de(datetime(2026, 1, 1))  # instant sans fuseau


def test_codes_de_recuperation_saisis_librement() -> None:  # @edge
    assert sf.normaliser_code(" ABCD-efgh-jkmn ") == "abcdefghjkmn"
    assert sf.normaliser_code("abcd efgh jkmn") == "abcdefghjkmn"
    assert sf.code_affiche("abcdefghjkmn") == "abcd-efgh-jkmn"
    for saisie in ("abcd-efgh-jkm", "abcd-efgh-jkmno", "abcd-efgh-jkm0", "abcd-efgh-jkml", "x" * 500, None, 7):
        assert sf.normaliser_code(saisie) is None


def test_le_lien_otpauth_n_injecte_aucun_parametre() -> None:  # @security SEC-K36
    lien = sf.lien_otpauth(RFC_SECRET, "a&secret=X#@exemple.test")
    assert lien.startswith("otpauth://totp/Todo:a%26secret%3DX%23@exemple.test?secret=")
    assert lien.count("secret=") == 1 and lien.count("&") == 4
    assert sf.secret_lu(sf.secret_affiche(RFC_SECRET)) == RFC_SECRET


@pytest.mark.parametrize(("reglage", "actif", "exige_pour", "etape"), [
    (sf.EXIGE, False, False, sf.ETAPE_ENROLEMENT),
    (sf.EXIGE, True, False, sf.ETAPE_CODE),
    (sf.FACULTATIF, False, False, sf.ETAPE_COMPLETE),
    (sf.FACULTATIF, False, True, sf.ETAPE_ENROLEMENT),
    (sf.FACULTATIF, True, False, sf.ETAPE_CODE),
    (sf.SUSPENDU, True, True, sf.ETAPE_COMPLETE),
    ("inconnu", False, False, sf.ETAPE_ENROLEMENT),
])
def test_l_etape_qui_suit_le_mot_de_passe(reglage, actif, exige_pour, etape) -> None:  # @security SEC-K37
    assert sf.etape_apres_mot_de_passe(reglage, actif, exige_pour) == etape
