"""Jeton d'accès — opaque. Seule son EMPREINTE est conservée : la valeur claire n'existe que dans
la réponse qui la remet à l'appelant. `kind` distingue la session (cookie) du jeton porteur, et
les deux sessions PARTIELLES du second facteur (ADR-003) : `mfa` (code attendu) et `enrolement`
(facteur à enrôler). Une session partielle n'ouvre que les routes du second facteur."""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime

SESSION = "session"
BEARER = "bearer"
MFA = "mfa"
ENROLEMENT = "enrolement"
PARTIAL = (MFA, ENROLEMENT)
KINDS = (SESSION, BEARER, MFA, ENROLEMENT)


@dataclass(frozen=True)
class AccessToken:
    token_hash: str
    account_id: str
    kind: str
    created_at: datetime
    expires_at: datetime

    def __post_init__(self) -> None:
        if self.kind not in KINDS:
            raise ValueError(f"Type de jeton inconnu : {self.kind}.")

    def is_expired(self, now: datetime) -> bool:
        return now >= self.expires_at
