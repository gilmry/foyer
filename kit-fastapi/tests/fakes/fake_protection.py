"""Coffre de clés en mémoire pour les tests (aucune base) : même contrat que le coffre PostgreSQL."""
from __future__ import annotations

from dataclasses import replace
from datetime import datetime

from app.domain.identity.account import Account
from app.domain.protection.chiffrement import CleEnveloppee
from app.domain.protection.protection import CleId, ClePersonne, Destruction


class FakeCoffre:
    def __init__(self) -> None:
        self._cles: dict[str, tuple[str, ClePersonne, bool]] = {}  # cle_id → (personne, clé, active)
        self.journal: list[Destruction] = []

    def active(self, personne: str) -> ClePersonne | None:
        return next((c for p, c, a in self._cles.values() if p == personne and a), None)

    def trouver(self, personne: str, cle_id: CleId) -> ClePersonne | None:
        trouvee = self._cles.get(cle_id.valeur)
        return trouvee[1] if trouvee and trouvee[0] == personne else None

    def creer_active(self, personne: str, cle: ClePersonne, maintenant: datetime) -> ClePersonne:
        deja = self.active(personne)
        if deja is not None:
            return deja
        self._cles[cle.id.valeur] = (personne, cle, True)
        return cle

    def remplacer_active(self, personne: str, cle: ClePersonne, maintenant: datetime) -> None:
        for k, (p, c, _) in list(self._cles.items()):
            if p == personne:
                self._cles[k] = (p, c, False)
        self._cles[cle.id.valeur] = (personne, cle, True)

    def cles(self, personne: str) -> list[CleId]:
        return [c.id for p, c, _ in self._cles.values() if p == personne]

    def detruire(self, personne: str, destruction: Destruction) -> None:
        trouvee = self._cles.get(destruction.cle_id.valeur)
        if trouvee and trouvee[0] == personne:
            del self._cles[destruction.cle_id.valeur]
        self.journal.append(destruction)

    def lot(self, apres: CleId | None, limite: int) -> list[tuple[str, ClePersonne]]:
        ids = sorted(k for k in self._cles if apres is None or k > apres.valeur)[:limite]
        return [(self._cles[k][0], self._cles[k][1]) for k in ids]

    def reenvelopper(self, personne: str, cle_id: CleId, ancienne: CleEnveloppee, nouvelle: CleEnveloppee) -> bool:
        trouvee = self._cles.get(cle_id.valeur)
        if not trouvee or trouvee[0] != personne or trouvee[1].enveloppee != ancienne:
            return False
        self._cles[cle_id.valeur] = (personne, ClePersonne(cle_id, nouvelle), trouvee[2])
        return True

    def rejouer_journal(self) -> int:
        for d in self.journal:
            self._cles.pop(d.cle_id.valeur, None)
        return len(self.journal)


class FakeAccountStore:
    """Stockage des comptes en mémoire (formes stockées, ADR-005 §9) : l'index est la clé d'unicité."""

    def __init__(self) -> None:
        self.comptes: dict[str, tuple[Account, str | None]] = {}
        self.externes: dict[tuple[str, str], str] = {}

    def find_by_index(self, email_index: str) -> Account | None:
        return next((a for a, i in self.comptes.values() if i is not None and i == email_index), None)

    def find_by_external(self, issuer: str, subject: str) -> Account | None:
        return self.find(self.externes.get((issuer, subject), ""))

    def add_external(self, account: Account, issuer: str, subject: str) -> bool:
        if (issuer, subject) in self.externes:
            return False
        self.externes[(issuer, subject)] = account.id
        self.comptes[account.id] = (account, None)
        return True

    def find(self, account_id: str) -> Account | None:
        trouve = self.comptes.get(account_id)
        return trouve[0] if trouve else None

    def add(self, account: Account, email_index: str) -> bool:
        if self.find_by_index(email_index) is not None:
            return False
        self.comptes[account.id] = (account, email_index)
        return True

    def delete(self, account_id: str) -> bool:
        return self.comptes.pop(account_id, None) is not None

    def set_email(self, account_id: str, email_index: str | None, email: str) -> None:
        compte, _ = self.comptes[account_id]
        self.comptes[account_id] = (replace(compte, email=email), email_index)

    def index_of(self, account_id: str) -> str | None:
        trouve = self.comptes.get(account_id)
        return trouve[1] if trouve else None
