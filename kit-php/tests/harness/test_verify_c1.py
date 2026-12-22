"""Règles C1 du contrat (harness/verify_c1_p1.py) : jeton porteur depuis la seule session
(SEC-K35, foyer#46) et session partielle du second facteur cantonnée à ses trois opérations
(SEC-K38, ADR-003)."""
from __future__ import annotations

import copy
import json
from pathlib import Path

from harness.verify_c1_p1 import regles_du_contrat

CONTRAT = json.loads((Path(__file__).resolve().parents[2] / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))


def _op(contrat: dict, operation_id: str) -> dict:
    for entree in contrat["paths"].values():
        for op in entree.values():
            if isinstance(op, dict) and op.get("operationId") == operation_id:
                return op
    raise KeyError(operation_id)


def test_le_contrat_du_kit_est_vert() -> None:  # @happy
    assert regles_du_contrat(CONTRAT) == []


def test_security_k35_un_jeton_sur_le_mot_de_passe_rougit() -> None:  # @security SEC-K35
    contrat = copy.deepcopy(CONTRAT)
    _op(contrat, "issueToken")["requestBody"] = {"content": {"application/json": {"schema": {"$ref": "#/components/schemas/Credentials"}}}}
    assert any("issueToken" in e for e in regles_du_contrat(contrat))
    contrat = copy.deepcopy(CONTRAT)
    _op(contrat, "issueToken")["security"] = [{"sessionCookie": []}, {"bearerToken": []}]
    assert any("issueToken" in e for e in regles_du_contrat(contrat))


def test_security_k38_la_session_partielle_hors_du_second_facteur_rougit() -> None:  # @security SEC-K38
    contrat = copy.deepcopy(CONTRAT)
    _op(contrat, "listTodos")["security"] = [{"bearerToken": []}, {"sessionCookie": []}, {"preauthCookie": []}]
    assert any("preauthCookie" in e and "/api/todos" in e for e in regles_du_contrat(contrat))


def test_security_k38_le_code_ne_se_verifie_que_sur_la_session_partielle() -> None:  # @security SEC-K38
    contrat = copy.deepcopy(CONTRAT)
    _op(contrat, "verifySecondFactor")["security"] = [{"preauthCookie": []}, {"sessionCookie": []}]
    assert any("verifySecondFactor" in e for e in regles_du_contrat(contrat))


def test_security_k46_un_effacement_par_jeton_porteur_rougit() -> None:  # @security SEC-K46
    contrat = copy.deepcopy(CONTRAT)
    _op(contrat, "eraseAccount")["security"] = [{"sessionCookie": []}, {"bearerToken": []}]
    assert any("eraseAccount" in e for e in regles_du_contrat(contrat))
