"""Le contrat du kit donne un exemple à chaque réponse de succès ; une réponse nue est relevée."""
from __future__ import annotations

import copy
import json
from pathlib import Path

from harness.exemples_contrat import reponses_sans_exemple

CONTRAT = json.loads((Path(__file__).resolve().parents[2] / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))


def test_chaque_reponse_du_contrat_a_son_exemple() -> None:  # @happy
    assert reponses_sans_exemple(CONTRAT) == []


def test_temoin_un_schema_de_reponse_sans_exemple_est_releve() -> None:  # @negative
    contrat = copy.deepcopy(CONTRAT)
    for schema in contrat["components"]["schemas"].values():
        schema.pop("example", None)
        schema.pop("examples", None)
    for operations in contrat["paths"].values():
        for operation in operations.values():
            for reponse in operation.get("responses", {}).values():
                for contenu in (reponse.get("content") or {}).values():
                    contenu.pop("example", None)
                    contenu.pop("examples", None)
    nues = reponses_sans_exemple(contrat)
    assert "GET /api/todos 200 application/json" in nues


def test_un_exemple_sur_le_media_suffit() -> None:  # @edge
    contrat = {"paths": {"/x": {"get": {"responses": {"200": {"content": {"application/json": {
        "schema": {"type": "object"}, "example": {}}}}, "422": {"content": {"application/json": {
        "schema": {"type": "object"}}}}}}}}}
    assert reponses_sans_exemple(contrat) == []
