"""Identité **déléguée** (ADR-006) — pur. Ce qu'un fournisseur OpenID Connect a établi, une fois
son jeton d'identité vérifié par l'adaptateur : l'émetteur, le sujet, le courriel.

Un compte délégué est désigné par le couple (émetteur, sujet), **jamais** par son courriel : un
fournisseur qui laisse ses utilisateurs choisir leur courriel ne doit pas ouvrir le compte interne
qui le porte (prise de compte)."""
from __future__ import annotations

from dataclasses import dataclass

from app.domain.text import is_storable

from . import rules

EXTERNE_MAX = 255


class ExternalIdentityRejectedError(Exception):
    """Identité déléguée inutilisable (sujet ou émetteur vide ou démesuré, courriel absent ou
    invalide) : la connexion est refusée."""


@dataclass(frozen=True)
class ExternalIdentity:
    issuer: str
    subject: str
    email: str

    @staticmethod
    def of(issuer: str, subject: str, email: str | None) -> ExternalIdentity:
        for valeur in (issuer, subject):
            if not valeur or not is_storable(valeur) or len(valeur) > EXTERNE_MAX:
                raise ExternalIdentityRejectedError("émetteur ou sujet invalide")
        courriel = rules.normalize_email(email or "")
        if not is_storable(courriel) or rules.validate(courriel, "x" * rules.PASSWORD_MIN):
            raise ExternalIdentityRejectedError("courriel absent ou invalide")
        return ExternalIdentity(issuer, subject, courriel)
