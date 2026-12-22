"""Contrat réduit aux opérations servies et C1 par opération servie (harness/contrat_servi.py),
importés par le fuzz et le DAST. Le spec servi par apiplatform est figé dans
tests/harness/apiplatform-servi.json (relevé de `/api/docs.jsonopenapi`, réduit aux chemins, verbes
et sécurité) ; la cible jetable, elle, le relit en direct à chaque passage
(harness/cible-jetable.sh)."""
from __future__ import annotations

import copy
import json
from pathlib import Path

from harness.contrat_servi import ecarts, reduire

ICI = Path(__file__).resolve().parent
CONTRAT = json.loads((ICI.parents[1] / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))
APIPLATFORM = json.loads((ICI / "apiplatform-servi.json").read_text(encoding="utf-8"))
VANILLA = {"paths": {
    "/api/health": {"get": {"security": []}},
    "/api/me": {"get": {"security": [{"bearerToken": []}]}},
    "/api/todos": {"get": {"security": [{"bearerToken": []}]}},
}}


def test_apiplatform_sert_tout_son_contrat() -> None:  # @happy
    reduit, gardees, total = reduire(CONTRAT, APIPLATFORM)
    assert gardees == total and reduit["paths"].keys() == CONTRAT["paths"].keys()
    assert ecarts(CONTRAT, APIPLATFORM) == []


def test_vanilla_sert_moins_et_par_le_seul_jeton() -> None:  # @happy
    reduit, gardees, total = reduire(CONTRAT, VANILLA)
    assert gardees == 3 and total > gardees and "/api/login" not in reduit["paths"]
    assert ecarts(CONTRAT, VANILLA) == []


def test_une_operation_non_servie_est_retiree_et_comptee() -> None:  # @edge
    genere = copy.deepcopy(APIPLATFORM)
    del genere["paths"]["/api/todos/{id}"]
    reduit, gardees, total = reduire(CONTRAT, genere)
    assert "/api/todos/{id}" not in reduit["paths"]
    assert total - gardees == 3
    assert "/api/todos/{id}" in CONTRAT["paths"]  # le contrat d'entrée n'est pas touché


def test_rien_de_servi_ne_garde_rien() -> None:  # @negative
    _, gardees, total = reduire(CONTRAT, {"paths": {}})
    assert gardees == 0 and total > 0


def test_une_operation_servie_hors_contrat_rougit() -> None:  # @negative
    genere = copy.deepcopy(VANILLA)
    genere["paths"]["/api/admin"] = {"get": {"security": [{"bearerToken": []}]}}
    assert ecarts(CONTRAT, genere) == ["GET /api/admin : servie par l'adaptateur, absente du contrat"]


def test_une_operation_plus_ouverte_qu_au_contrat_rougit() -> None:  # @security SEC-K08
    genere = copy.deepcopy(VANILLA)
    genere["paths"]["/api/todos"]["get"]["security"] = []
    genere["paths"]["/api/me"]["get"]["security"] = [{"apiKey": []}]
    assert ecarts(CONTRAT, genere) == [
        "GET /api/me : schéma(s) ['apiKey'] hors du contrat",
        "GET /api/todos : ouverte par l'adaptateur, le contrat exige une identité",
    ]


VANILLA_DELEGUE = {"paths": {
    "/api/auth/oidc/start": {"get": {"security": []}},
    "/api/logout": {"post": {"security": [{"sessionCookie": []}]}},
    "/api/tokens": {"post": {"security": [{"sessionCookie": []}]}},
    "/api/todos": {"get": {"security": [{"sessionCookie": []}, {"bearerToken": []}]}},
}}


def test_vanilla_en_identite_deleguee_session_ou_jeton() -> None:  # @happy
    assert ecarts(CONTRAT, VANILLA_DELEGUE) == []


def test_vanilla_en_identite_deleguee_n_ouvre_pas_plus_que_le_contrat() -> None:  # @security SEC-K51
    genere = copy.deepcopy(VANILLA_DELEGUE)
    genere["paths"]["/api/tokens"]["post"]["security"] = [{"bearerToken": []}]
    genere["paths"]["/api/todos"]["get"]["security"] = [{"sessionCookie": []}, {"apiKey": []}]
    assert ecarts(CONTRAT, genere) == [
        "GET /api/todos : schéma(s) ['apiKey'] hors du contrat",
        "POST /api/tokens : schéma(s) ['bearerToken'] hors du contrat",
    ]
