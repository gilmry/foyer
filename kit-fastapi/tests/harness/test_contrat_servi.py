"""Contrat réduit aux opérations servies (harness/contrat_servi.py), importé par le fuzz et le DAST."""
from __future__ import annotations

import copy
import json
from pathlib import Path

from harness.contrat_servi import reduire

CONTRAT = json.loads((Path(__file__).resolve().parents[2] / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))


def _genere() -> dict:
    from app.http.api import app
    return copy.deepcopy(app.openapi())


def test_le_kit_sert_tout_son_contrat() -> None:  # @happy
    reduit, gardees, total = reduire(CONTRAT, _genere())
    assert gardees == total and reduit["paths"].keys() == CONTRAT["paths"].keys()


def test_une_operation_non_servie_est_retiree_et_comptee() -> None:  # @edge
    genere = _genere()
    del genere["paths"]["/api/todos/{id}"]
    reduit, gardees, total = reduire(CONTRAT, genere)
    assert "/api/todos/{id}" not in reduit["paths"]
    assert total - gardees == 3
    assert "/api/todos/{id}" in CONTRAT["paths"]  # le contrat d'entrée n'est pas touché


def test_rien_de_servi_ne_garde_rien() -> None:  # @negative
    _, gardees, total = reduire(CONTRAT, {"paths": {}})
    assert gardees == 0 and total > 0
