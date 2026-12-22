"""Règle C1 du gate `verify`, éprouvée sur des contrats et des specs générés modifiés À LA MAIN.

Le code rejoint `openapi/todos.openapi.json` opération par opération : une opération servie dont la
forme diffère du contrat est rouge, une opération servie absente du contrat aussi ; les opérations
pas encore servies sont listées à part (`a-servir.txt`), sans rougir, sauf avec `CONTRAT_COMPLET=1`.
Les fonctions de `harness/verify.py` sont pures : ces tests n'écrivent rien."""
from __future__ import annotations

import copy
import json
from pathlib import Path

from harness import verify

RACINE = Path(__file__).resolve().parents[2]
CONTRAT = json.loads((RACINE / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))


def _genere() -> dict:
    from app.http.api import app
    return copy.deepcopy(app.openapi())


def test_le_code_tient_le_contrat_et_le_sert_en_entier() -> None:  # @happy
    genere = _genere()
    assert verify.c1_ecarts(CONTRAT, genere) == []
    assert verify.c1_regles_du_contrat(CONTRAT) == []
    assert verify.a_servir(CONTRAT, genere) == []


def test_textes_et_exemples_ne_comptent_pas() -> None:  # @happy
    contrat = copy.deepcopy(CONTRAT)
    op = contrat["paths"]["/api/todos"]["post"]
    op["summary"], op["description"] = "Autre résumé", "Autre description"
    assert verify.c1_ecarts(contrat, _genere()) == []


def test_une_operation_du_contrat_pas_encore_servie_est_listee_sans_rougir() -> None:  # @edge
    genere = _genere()
    del genere["paths"]["/api/todos/{id}"]["delete"]
    assert verify.c1_ecarts(CONTRAT, genere) == []
    assert verify.a_servir(CONTRAT, genere) == [("deleteTodo", "DELETE", "/api/todos/{id}")]
    assert verify.c1_complet(CONTRAT, genere, complet=False) == []
    assert verify.c1_complet(CONTRAT, genere, complet=True)  # CONTRAT_COMPLET=1 : rouge


def test_une_operation_servie_absente_du_contrat_rougit() -> None:  # @negative
    genere = _genere()
    genere["paths"]["/api/horscontrat"] = {"get": {"operationId": "horsContrat", "responses": {"200": {"description": "OK"}}}}
    assert verify.c1_ecarts(CONTRAT, genere) == ["GET /api/horscontrat : servie par le code, absente du contrat"]


def test_une_forme_differente_rougit() -> None:  # @negative
    genere = _genere()
    genere["paths"]["/api/todos"]["post"]["responses"]["299"] = {"description": "inventé"}
    assert any("/paths//api/todos/post/responses/299" in e for e in verify.c1_ecarts(CONTRAT, genere))


def test_un_schema_cite_qui_change_rougit() -> None:  # @negative
    genere = _genere()
    genere["components"]["schemas"]["TodoView"]["properties"]["inventee"] = {"type": "string"}
    assert any(e.startswith("/schemas/TodoView") for e in verify.c1_ecarts(CONTRAT, genere))


def test_une_operation_des_todos_sans_identite_au_contrat_rougit() -> None:  # @negative
    contrat = copy.deepcopy(CONTRAT)
    contrat["paths"]["/api/todos"]["get"]["security"] = []
    assert verify.c1_regles_du_contrat(contrat) == ["C1: GET /api/todos n'exige pas d'identité dans le contrat"]


def test_un_jeton_porteur_sur_le_seul_mot_de_passe_rougit() -> None:  # @security SEC-K35
    sur_identifiants = copy.deepcopy(CONTRAT)
    op = sur_identifiants["paths"]["/api/auth/token"]["post"]
    op["security"] = []
    op["requestBody"] = {"content": {"application/json": {"schema": {"$ref": "#/components/schemas/CredentialsInput"}}}}
    par_jeton = copy.deepcopy(CONTRAT)
    par_jeton["paths"]["/api/auth/token"]["post"]["security"] = [{"bearerAuth": []}, {"sessionCookie": []}]
    for contrat in (sur_identifiants, par_jeton):
        constats = verify.c1_regles_du_contrat(contrat)
        assert len(constats) == 1 and "issueToken" in constats[0]


def test_la_session_partielle_hors_du_second_facteur_rougit() -> None:  # @security SEC-K38
    assert verify.c1_regles_du_contrat(CONTRAT) == []
    sur_les_todos = copy.deepcopy(CONTRAT)
    sur_les_todos["paths"]["/api/todos"]["get"]["security"].append({"preauthCookie": []})
    verification_sur_session = copy.deepcopy(CONTRAT)
    verification_sur_session["paths"]["/api/auth/second-factor/verify"]["post"]["security"] = [
        {"preauthCookie": []}, {"sessionCookie": []}]
    enrolement_par_jeton = copy.deepcopy(CONTRAT)
    enrolement_par_jeton["paths"]["/api/auth/second-factor/enrolment"]["post"]["security"].append(
        {"bearerAuth": []})
    for contrat, attendu in ((sur_les_todos, "preauthCookie"), (verification_sur_session, "verifySecondFactor"),
                             (enrolement_par_jeton, "startSecondFactorEnrolment")):
        constats = verify.c1_regles_du_contrat(contrat)
        assert any(attendu in c for c in constats), constats
