"""Aléa du second facteur : secret TOTP et codes de récupération, tirés du générateur du système."""
from __future__ import annotations

import secrets

from app.domain.identity import second_factor as sf


class AleaDuSecondFacteur:
    def secret_totp(self) -> bytes:
        return secrets.token_bytes(sf.SECRET_OCTETS)

    def code_de_recuperation(self) -> str:
        return "".join(secrets.choice(sf.ALPHABET) for _ in range(sf.LONGUEUR_CODE))
