"""Cas d'usage : renouveler les clés d'une personne après une compromission (ADR-005 §6.3).

Une nouvelle clé, les données (courriel et titres) réécrites dessous, **puis** les anciennes clés détruites (motif
`compromission`). Une interruption ne perd rien : les anciennes clés restent tant que la réécriture
n'est pas finie, et le renouvellement se rejoue."""
from __future__ import annotations

from datetime import timedelta

from app.domain.protection.comptes_proteges import ComptesProteges
from app.domain.protection.protection import ClesOuvertes, Motif
from app.domain.protection.todos_proteges import TodosProteges

from .effacer_personne import RETENTION_DU_JOURNAL


class RenouvelerCles:
    def __init__(self, todos: TodosProteges, comptes: ComptesProteges,
                 retention: timedelta = RETENTION_DU_JOURNAL) -> None:
        self._todos = todos
        self._comptes = comptes
        self._retention = retention

    def execute(self, personne: str) -> int:
        """Rend le nombre de todos réécrits."""
        protecteur = self._todos.protecteur
        ouvertes = ClesOuvertes()
        try:
            nouvelle, anciennes = protecteur.renouveler(personne, ouvertes)
            # Le courriel est rechiffré AVANT la destruction de l'ancienne clé : un compte n'est
            # jamais perdu par un renouvellement.
            self._comptes.reecrire(personne, nouvelle, ouvertes)
            n = self._todos.reecrire(personne, nouvelle, ouvertes)
        finally:
            ouvertes.fermer()
        for cle_id in anciennes:
            protecteur.detruire(personne, cle_id, Motif.COMPROMISSION, self._retention)
        return n
