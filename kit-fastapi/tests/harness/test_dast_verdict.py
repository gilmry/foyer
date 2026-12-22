"""Gate `dast` : le verdict (harness/dast_verdict.py) lit les statuts de la cible dans son journal,
au format texte d'uvicorn comme en JSON, et échoue fermé sur un journal illisible."""
from __future__ import annotations

import json

from harness import dast_verdict as v


def _ligne(message: str, logger: str = "uvicorn.access") -> str:
    return json.dumps({"level": "INFO", "logger": logger, "message": message})


def test_les_statuts_sont_lus_dans_le_journal_json() -> None:  # @happy
    journal = "\n".join([
        _ligne('127.0.0.1:1 - "GET /api/health HTTP/1.1" 200'),
        _ligne('10.0.0.4:2 - "POST /api/auth/login HTTP/1.1" 400'),
        _ligne('10.0.0.4:2 - "GET /api/todos HTTP/1.1" 401'),
    ])
    assert v.codes(journal) == {"2": 1, "4": 2}


def test_le_format_texte_d_uvicorn_est_lu() -> None:  # @happy
    assert v.codes('INFO:     10.0.0.4:2 - "GET /x HTTP/1.1" 503 Service Unavailable') == {"5": 1}


def test_une_5xx_ou_une_regle_hors_tri_rougit() -> None:  # @negative
    assert any("5xx" in r for r in v.raisons_du_rouge({"2": 3, "5": 1}, hors_tri=[]))
    assert v.raisons_du_rouge({"2": 3}, hors_tri=["40012"]) == ["règle 40012 hors du tri"]
    assert v.raisons_du_rouge({"2": 3, "4": 1}, hors_tri=[]) == []


def test_un_journal_sans_aucune_reponse_lisible_rougit() -> None:  # @edge
    """Échec fermé : si le format du journal change, le gate ne passe pas vert à l'aveugle."""
    journal = "\n".join([_ligne("démarrage", logger="uvicorn.error"), "texte libre"])
    assert any("aucune réponse" in r for r in v.raisons_du_rouge(v.codes(journal), hors_tri=[]))
