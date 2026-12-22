"""Comptes **protégés** (ADR-005 §9) : le courriel est une donnée personnelle comme le titre d'un
todo — Python pur.

Aux nouveaux standards, il est **chiffré sous la clé de sa personne** (illisible après effacement,
sauvegardes comprises) et retrouvé par son **index aveugle** : un HMAC calculé par le service de
clés, sous une clé d'index qui ne le quitte jamais. Aux anciens standards, l'index est le courriel
lui-même et rien ne change.

L'adaptateur de persistance implémente `AccountStore` (formes stockées seulement, jamais une clé) ;
`ComptesProteges` en fait l'`AccountRepository` du kit. Un compte dont la clé a été détruite
**n'existe plus** : introuvable par son courriel comme par son identifiant (connexion et session
restaurées refusées)."""
from __future__ import annotations

from dataclasses import replace
from typing import Protocol

from app.domain.identity.account import Account

from .protection import CleId, ClesOuvertes, Protecteur

CONTEXTE_INDEX_COURRIEL = "courriel"
"""Contexte de l'index aveugle du courriel (séparation des usages de la clé d'index)."""


def contexte_courriel(account_id: str) -> str:
    """Contexte du courriel chiffré : recopié sur un autre compte, il ne s'ouvre pas."""
    return f"compte:{account_id}:email"


class AccountStore(Protocol):
    """Port de **stockage** des comptes : `email` y est la forme stockée (claire ou `pp1:…`),
    `email_index` la clé de recherche et d'unicité (courriel normalisé ou index aveugle)."""

    def find_by_index(self, email_index: str) -> Account | None: ...

    def find(self, account_id: str) -> Account | None: ...

    def add(self, account: Account, email_index: str) -> bool:
        """False si l'index est déjà pris (rien n'est écrit)."""
        ...

    def delete(self, account_id: str) -> bool: ...

    def set_email(self, account_id: str, email_index: str | None, email: str) -> None: ...

    def index_of(self, account_id: str) -> str | None:
        """L'index rangé du compte (réécriture : rétrofit, renouvellement) ; None pour un compte
        délégué (ADR-006), qui n'a pas d'index."""
        ...

    def find_by_external(self, issuer: str, subject: str) -> Account | None: ...

    def add_external(self, account: Account, issuer: str, subject: str) -> bool:
        """Compte délégué : sans index (son courriel ne rencontre jamais les comptes internes)."""
        ...


class ComptesProteges:
    """Implémente `AccountRepository` au-dessus d'un `AccountStore` et d'un `Protecteur`."""

    def __init__(self, store: AccountStore, protecteur: Protecteur) -> None:
        self.store = store
        self.protecteur = protecteur

    def _index(self, email: str) -> str:
        return self.protecteur.indexer(CONTEXTE_INDEX_COURRIEL, email)

    def _ouvrir(self, stocke: Account | None, ouvertes: ClesOuvertes) -> Account | None:
        if stocke is None:
            return None
        clair = self.protecteur.devoiler(stocke.id, contexte_courriel(stocke.id), stocke.email, ouvertes)
        return None if clair is None else replace(stocke, email=clair)

    def _lire(self, stocke: Account | None) -> Account | None:
        ouvertes = ClesOuvertes()
        try:
            return self._ouvrir(stocke, ouvertes)
        finally:
            ouvertes.fermer()

    def find_by_email(self, email: str) -> Account | None:
        return self._lire(self.store.find_by_index(self._index(email)))

    def find(self, account_id: str) -> Account | None:
        return self._lire(self.store.find(account_id))

    def add(self, account: Account) -> bool:
        """La clé de la personne naît avec son courriel chiffré. Si l'index est déjà pris, cette
        clé reste orpheline : elle ne chiffre rien et ne nomme personne."""
        index = self._index(account.email)
        ouvertes = ClesOuvertes()
        try:
            email = self.protecteur.proteger(account.id, contexte_courriel(account.id), account.email, ouvertes)
        finally:
            ouvertes.fermer()
        return self.store.add(replace(account, email=email), index)

    def find_by_external(self, issuer: str, subject: str) -> Account | None:
        return self._lire(self.store.find_by_external(issuer, subject))

    def add_external(self, account: Account, issuer: str, subject: str) -> bool:
        """Compte délégué (ADR-006) : son courriel est chiffré sous sa clé comme les autres, mais
        sans index aveugle — on ne le cherche jamais par le courriel."""
        ouvertes = ClesOuvertes()
        try:
            email = self.protecteur.proteger(account.id, contexte_courriel(account.id), account.email, ouvertes)
        finally:
            ouvertes.fermer()
        return self.store.add_external(replace(account, email=email), issuer, subject)

    def delete(self, account_id: str) -> bool:
        return self.store.delete(account_id)

    def reecrire(self, account_id: str, active: CleId | None, ouvertes: ClesOuvertes) -> bool:
        """Réécrit le courriel s'il n'est pas sous la forme attendue (clair hérité, autre clé que
        l'active, ou index qui n'est pas l'index aveugle) ; rend True s'il l'a été. Un compte dont
        la clé est détruite reste tel quel : il n'y a plus rien à réécrire."""
        stocke = self.store.find(account_id)
        compte = self._ouvrir(stocke, ouvertes)
        if stocke is None or compte is None:
            return False
        index_range = self.store.index_of(account_id)
        # Un compte délégué (ADR-006) n'a pas d'index et n'en reçoit jamais.
        index = None if index_range is None else self._index(compte.email)
        if index == index_range and not self.protecteur.a_reecrire(stocke.email, active):
            return False
        email = self.protecteur.proteger(account_id, contexte_courriel(account_id), compte.email, ouvertes)
        self.store.set_email(account_id, index, email)
        return True
