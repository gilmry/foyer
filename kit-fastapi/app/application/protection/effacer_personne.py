"""Cas d'usage : droit à l'effacement (ADR-005 §5).

**D'abord les clés** de la personne (ce sont elles qui rendent ses données illisibles partout,
sauvegardes comprises), **puis** le compte et ce qui en dépend. Si le second temps échoue, le
premier tient : les données restantes sont déjà illisibles, et l'effacement se rejoue."""
from __future__ import annotations

from datetime import timedelta

from app.domain.identity.exceptions import AccountValidationError
from app.domain.identity.ports import AccountRepository
from app.domain.protection.protection import Motif, Protecteur

PHRASE_DE_CONFIRMATION = "effacer mon compte"
RETENTION_DU_JOURNAL = timedelta(days=365)


class EffacerPersonne:
    def __init__(self, accounts: AccountRepository, protecteur: Protecteur,
                 retention: timedelta = RETENTION_DU_JOURNAL) -> None:
        self._accounts = accounts
        self._protecteur = protecteur
        self._retention = retention

    def execute(self, personne: str, confirmation: str | None = PHRASE_DE_CONFIRMATION) -> dict:
        """`confirmation` : la phrase tapée par la personne (la route l'exige) ; la commande
        d'opérateur la donne d'office."""
        if confirmation != PHRASE_DE_CONFIRMATION:
            raise AccountValidationError([f"Pour effacer le compte, écrivez « {PHRASE_DE_CONFIRMATION} »."])
        cles = self._protecteur.detruire_tout(personne, Motif.EFFACEMENT, self._retention)
        supprime = self._accounts.delete(personne)
        return {"erased": supprime, "keysDestroyed": cles}
