"""Fixtures partagées des tests HTTP : `world` joue chaque test sur les DEUX adaptateurs (FastAPI,
Starlette), sans base. Définie dans `test_hardening.py`, exposée ici pour les autres fichiers."""
from tests.http.test_hardening import world  # noqa: F401
