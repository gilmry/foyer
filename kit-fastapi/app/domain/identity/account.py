"""Compte — pur. Ne porte jamais de mot de passe en clair, seulement son hachage ; un compte
délégué à un fournisseur d'identité (ADR-006) n'a pas de mot de passe (`password_hash` à None)."""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime


@dataclass(frozen=True)
class Account:
    id: str
    email: str
    password_hash: str | None
    created_at: datetime

    def to_view(self) -> dict:
        """Vue de sérialisation — le hachage n'en fait JAMAIS partie."""
        return {"id": self.id, "email": self.email}
