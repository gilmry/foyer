"""Cloisonnement ÉNUMÉRÉ depuis le contrat : les opérations ne sont pas listées ici, elles sont
lues dans `openapi/todos.openapi.json`. Une route ajoutée demain est couverte sans y penser, et ce
test ÉCHOUE tant qu'il ne sait pas l'éprouver (échec fermé) :

- une route servie sous /api et absente du contrat est refusée (les deux adaptateurs) ;
- une opération sans identité exigée doit figurer dans PUBLIQUES ;
- une opération protégée refuse un appelant sans identité (SEC-K08) ;
- une opération à identifiant doit avoir un FABRICANT ; l'objet de A, demandé par B, rend
  exactement la réponse d'un objet inexistant, et reste intact (SEC-K30, SEC-K31) ;
- une lecture sans identifiant ne rend à B rien de ce que A a créé (SEC-K30).

Sans base : doubles en mémoire, FastAPI et Starlette. Le même parcours sur PostgreSQL est dans les
gates `integration` et `e2e`."""
from __future__ import annotations

import importlib
import json
import re
from pathlib import Path

import pytest

CONTRAT = json.loads((Path(__file__).resolve().parents[2] / "openapi" / "todos.openapi.json").read_text(encoding="utf-8"))
VERBES = ("get", "post", "put", "patch", "delete")
OPERATIONS = [(verbe, chemin, op) for chemin, entree in CONTRAT["paths"].items()
              for verbe, op in entree.items() if verbe in VERBES]
SECRET = "un mot de passe assez long"
MARQUE = "secret-de-A-7f3c"
INEXISTANT = "00000000-0000-4000-8000-000000000000"

# --- Ce que le projet déclare, et rien d'autre ---------------------------------------------------
# Opérations ouvertes sans identité. En ajouter une est une décision, relue ici.
PUBLIQUES = {"health", "register", "login", "authConfig", "oidcStart", "oidcCallback"}
# Pour chaque chemin à identifiant : comment A crée l'objet visé. Rend la valeur du paramètre.
FABRICANTS = {
    "/api/todos/{id}": lambda client, entetes: client.post("/api/todos", json={"title": MARQUE}, headers=entetes).json()["id"],
}
# Un corps valide par opération qui en exige un.
CORPS = {"createTodo": {"title": "tâche"}, "verifySecondFactor": {"code": "123456"},
         "confirmSecondFactorEnrolment": {"code": "123456"},
         "eraseAccount": {"confirmation": "effacer mon compte"}}


def _compte(client, courriel: str) -> dict:
    from tests.http.test_hardening import porteur
    client.post("/api/auth/register", json={"email": courriel, "password": SECRET})
    return {"Authorization": f"Bearer {porteur(client, courriel)}"}


def _appel(client, verbe: str, chemin: str, op: dict, entetes: dict, valeur: str = INEXISTANT):
    url = re.sub(r"\{[^}]+\}", valeur, chemin)
    corps = CORPS.get(op.get("operationId"))
    if corps is None and op.get("requestBody", {}).get("required"):
        pytest.fail(f"{verbe.upper()} {chemin} exige un corps : ajouter un corps valide à CORPS")
    return client.request(verbe.upper(), url, headers=entetes, **({"json": corps} if corps is not None else {}))


@pytest.mark.parametrize("module", ["app.http.api", "app.http.starlette_app"])
def test_toute_route_servie_sous_api_est_au_contrat(module: str) -> None:  # @security SEC-K30
    au_contrat = {(verbe.upper(), chemin) for verbe, chemin, _ in OPERATIONS}
    servies = set()
    for route in importlib.import_module(module).app.routes:
        chemin = getattr(route, "path", "")
        if not chemin.startswith("/api"):
            continue
        methodes = getattr(route, "methods", None)
        assert methodes, f"{module} : {chemin} n'est pas une route simple, le contrat ne peut pas la décrire"
        servies |= {(m, chemin) for m in methodes if m not in ("HEAD", "OPTIONS")}
    assert servies - au_contrat == set(), f"{module} : routes servies hors contrat, donc hors de ce test"
    assert au_contrat - servies == set(), f"{module} : opérations du contrat non servies"


def test_toute_operation_ouverte_est_declaree_publique() -> None:  # @security SEC-K08
    ouvertes = {op.get("operationId") for _, _, op in OPERATIONS if not op.get("security")}
    assert ouvertes == PUBLIQUES, "une opération sans identité exigée doit être décidée, dans PUBLIQUES"


def test_toute_operation_protegee_refuse_un_appelant_sans_identite(world) -> None:  # @security SEC-K08
    client, _, _ = world
    for verbe, chemin, op in OPERATIONS:
        if op.get("security"):
            reponse = _appel(client, verbe, chemin, op, {})
            assert reponse.status_code == 401, f"{verbe.upper()} {chemin} sans identité → {reponse.status_code}"


def test_l_objet_d_autrui_est_un_objet_inexistant_sur_chaque_operation(world) -> None:  # @security SEC-K30 SEC-K31
    client, _, _ = world
    a, b = _compte(client, "a@exemple.test"), _compte(client, "b@exemple.test")
    eprouvees = 0
    for verbe, chemin, op in OPERATIONS:
        if not op.get("security") or "{" not in chemin:
            continue
        assert chemin in FABRICANTS, f"{verbe.upper()} {chemin} : aucun fabricant, le cloisonnement n'est pas éprouvé"
        lecture = re.sub(r"\{[^}]+\}", "{}", chemin)
        cible = FABRICANTS[chemin](client, a)
        avant = client.get(lecture.format(cible), headers=a)
        assert avant.status_code == 200, f"le fabricant de {chemin} n'a pas créé d'objet lisible par A"
        autrui = _appel(client, verbe, chemin, op, b, cible)
        inconnu = _appel(client, verbe, chemin, op, b, INEXISTANT)
        assert autrui.status_code == 404, f"{verbe.upper()} {chemin} : B obtient {autrui.status_code} sur l'objet de A"
        assert (autrui.status_code, autrui.text) == (inconnu.status_code, inconnu.text), \
            f"{verbe.upper()} {chemin} : la réponse distingue l'objet d'autrui de l'objet inexistant"
        apres = client.get(lecture.format(cible), headers=a)
        assert (apres.status_code, apres.text) == (avant.status_code, avant.text), \
            f"{verbe.upper()} {chemin} : l'objet de A a changé après l'appel de B"
        eprouvees += 1
    attendues = sum(1 for _, chemin, op in OPERATIONS if op.get("security") and "{" in chemin)
    assert eprouvees == attendues and eprouvees > 0


def test_aucune_lecture_ne_rend_a_b_ce_que_a_a_cree(world) -> None:  # @security SEC-K30
    client, _, _ = world
    a, b = _compte(client, "a@exemple.test"), _compte(client, "b@exemple.test")
    crees = [fabriquer(client, a) for fabriquer in FABRICANTS.values()]
    assert crees, "aucun fabricant : rien à chercher chez B"
    for verbe, chemin, op in OPERATIONS:
        if verbe == "get" and op.get("security") and "{" not in chemin:
            reponse = client.get(chemin, headers=b)
            assert reponse.status_code == 200
            assert MARQUE not in reponse.text and not any(str(c) in reponse.text for c in crees), \
                f"GET {chemin} rend à B un objet de A"
            assert MARQUE in client.get(chemin, headers=a).text or chemin == "/api/auth/me"
