"""Tests de propriétés des règles d'identité (Hypothesis, profil `kit`) : courriel, mot de passe,
normalisation, bornes avant hachage."""
from __future__ import annotations

from hypothesis import given
from hypothesis import strategies as st

from app.domain.identity import rules

TOUT_TEXTE = st.text(alphabet=st.characters(), max_size=200)
COURRIEL = st.from_regex(r"[A-Za-z0-9._+-]{1,20}@[A-Za-z0-9-]{1,20}\.[A-Za-z]{2,6}", fullmatch=True)
MOT_DE_PASSE = st.text(alphabet=st.characters(exclude_categories=["Cs"], exclude_characters="\x00"),
                       min_size=rules.PASSWORD_MIN, max_size=rules.PASSWORD_MAX)


@given(TOUT_TEXTE)
def test_normaliser_un_courriel_est_idempotent(courriel: str) -> None:  # @edge
    une_fois = rules.normalize_email(courriel)
    assert rules.normalize_email(une_fois) == une_fois


@given(COURRIEL, MOT_DE_PASSE)
def test_un_courriel_et_un_mot_de_passe_dans_les_bornes_sont_acceptes(courriel: str, mdp: str) -> None:  # @happy
    assert rules.validate(courriel, mdp) == []
    assert rules.acceptable_for_login(courriel, mdp)


@given(COURRIEL, st.text(max_size=rules.PASSWORD_MIN - 1))
def test_un_mot_de_passe_trop_court_est_toujours_refuse(courriel: str, mdp: str) -> None:  # @negative
    assert rules.validate(courriel, mdp) != []


@given(COURRIEL, st.integers(min_value=rules.PASSWORD_MAX + 1, max_value=rules.PASSWORD_MAX + 2000))
def test_un_mot_de_passe_demesure_est_refuse_avant_tout_hachage(courriel: str, longueur: int) -> None:  # @security SEC-K07
    mdp = "a" * longueur
    assert rules.validate(courriel, mdp) != []
    assert not rules.acceptable_for_login(courriel, mdp)


@given(TOUT_TEXTE, st.sampled_from(["\x00", "\ud800"]), MOT_DE_PASSE)
def test_un_courriel_non_stockable_est_refuse_partout(debut: str, piege: str, mdp: str) -> None:  # @security SEC-K07
    courriel = debut + piege + "@exemple.org"
    assert rules.validate(courriel, mdp) != []
    assert not rules.acceptable_for_login(courriel, mdp)


@given(TOUT_TEXTE, MOT_DE_PASSE)
def test_un_courriel_accepte_a_exactement_une_arobase_et_aucun_blanc(courriel: str, mdp: str) -> None:  # @edge
    if rules.validate(courriel, mdp) == []:
        normalise = rules.normalize_email(courriel)
        assert normalise.count("@") == 1 and not any(c.isspace() for c in normalise)
        assert len(normalise) <= rules.EMAIL_MAX
