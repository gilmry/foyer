"""Adaptateur OpenBao, accès AppRole (ADR-005 §11), sans réseau : `urlopen` simulé."""
from __future__ import annotations

import io
import json
import urllib.error

import pytest

from app.adapter.protection import chiffreurs
from app.adapter.protection.chiffreurs import OpenBao
from app.domain.protection.chiffrement import Indisponible


class _Bao:
    """OpenBao simulé : un login AppRole rend un jeton, le hmac exige le dernier jeton émis."""

    def __init__(self) -> None:
        self.jetons = 0
        self.valide = ""
        self.secret_detruit = False
        self.logins = 0

    def __call__(self, requete, timeout=None):
        chemin = requete.full_url.split("8200", 1)[1]
        if chemin == "/v1/auth/approle/login":
            self.logins += 1
            if self.secret_detruit:
                raise urllib.error.HTTPError(requete.full_url, 400, "invalid role or secret ID", {}, None)
            self.jetons += 1
            self.valide = f"jeton-{self.jetons}"
            return io.BytesIO(json.dumps({"auth": {"client_token": self.valide, "lease_duration": 3600}}).encode())
        if requete.get_header("X-vault-token") != self.valide:
            raise urllib.error.HTTPError(requete.full_url, 403, "permission denied", {}, None)
        return io.BytesIO(json.dumps({"data": {"hmac": "vault:v1:abc"}}).encode())


@pytest.fixture
def bao(monkeypatch):
    simule = _Bao()
    monkeypatch.setattr(chiffreurs.urllib.request, "urlopen", simule)
    return simule


def _adaptateur() -> OpenBao:
    return OpenBao("http://bao:8200", "kit-fastapi", role_id="r", secret_id="s")


def test_jeton_approle_expire_une_seule_reconnexion(bao) -> None:  # @security SEC-K41
    adaptateur = _adaptateur()
    assert adaptateur.indexer("courriel", "a@exemple.test") == "vault:v1:abc"
    bao.valide = "revoque"  # le jeton de l'application a expiré côté OpenBao
    assert adaptateur.indexer("courriel", "a@exemple.test") == "vault:v1:abc"
    assert bao.logins == 2


def test_acces_coupe_503_jamais_500(bao) -> None:  # @security SEC-K41
    adaptateur = _adaptateur()
    adaptateur.indexer("courriel", "a@exemple.test")
    bao.valide, bao.secret_detruit = "revoque", True  # couper-acces : secret-id détruit, baux révoqués
    with pytest.raises(Indisponible):
        adaptateur.indexer("courriel", "a@exemple.test")
    assert bao.logins == 2  # une seule tentative de reconnexion, pas de boucle
