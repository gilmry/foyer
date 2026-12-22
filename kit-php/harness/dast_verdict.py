"""Verdict du gate `dast` : règles ZAP hors du tri et statuts de la cible lus dans son journal.

Le journal de la cible peut être au format texte d'uvicorn ou en JSON (une ligne par objet, la
ligne d'accès dans `message`) : les deux sont lus. Échec fermé : un journal où aucune réponse n'est
lisible rend le gate rouge (jamais de vert sans mesure ; un changement de format du journal ne
doit pas faire passer une 5xx en silence).
"""
from __future__ import annotations

import collections
import json
import re

_STATUT = re.compile(r'HTTP/\d(?:\.\d)?" (\d)\d\d\b')


def codes(journal: str) -> dict:
    """Classe de statut (« 2 », « 4 », « 5 »…) → nombre de réponses lues dans le journal."""
    compte = collections.Counter()
    for ligne in journal.splitlines():
        texte = ligne
        try:
            objet = json.loads(ligne)
            if isinstance(objet, dict):
                texte = str(objet.get("message", ""))
        except ValueError:
            pass
        compte.update(m.group(1) for m in _STATUT.finditer(texte))
    return dict(compte)


def raisons_du_rouge(statuts: dict, hors_tri: list) -> list:
    raisons = ["règle %s hors du tri" % r for r in hors_tri]
    if not statuts:
        raisons.append("aucune réponse de la cible lue dans son journal (format inconnu ?)")
    if statuts.get("5"):
        raisons.append("%d réponse(s) 5xx de la cible" % statuts["5"])
    return raisons
