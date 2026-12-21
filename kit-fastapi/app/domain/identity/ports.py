"""Ports de l'identité — implémentés par des adaptateurs (persistance, Argon2, aléa)."""
from __future__ import annotations

from datetime import datetime
from typing import Protocol

from .account import Account
from .second_factor import SecondFactor
from .token import AccessToken


class AccountRepository(Protocol):
    def find_by_email(self, email: str) -> Account | None: ...

    def find(self, account_id: str) -> Account | None: ...

    def add(self, account: Account) -> bool:
        """False si le courriel est déjà pris (rien n'est écrit)."""
        ...

    def delete(self, account_id: str) -> bool:
        """Supprime le compte et tout ce qui en dépend (sessions, jetons, second facteur, todos) ;
        False s'il n'existait pas. Effacement d'une personne (ADR-005)."""
        ...

    def find_by_external(self, issuer: str, subject: str) -> Account | None:
        """Compte délégué (ADR-006), par (émetteur, sujet) ; jamais par le courriel."""
        ...

    def add_external(self, account: Account, issuer: str, subject: str) -> bool:
        """Crée un compte délégué, sans mot de passe ; False si (émetteur, sujet) est déjà pris.
        Son courriel n'entre pas dans l'index des comptes internes : il ne les rencontre jamais."""
        ...


class PasswordHasher(Protocol):
    def hash(self, password: str) -> str: ...

    def verify(self, password_hash: str, password: str) -> bool:
        """Comparaison en temps constant ; False pour un hachage illisible."""
        ...

    def dummy_verify(self, password: str) -> None:
        """Même travail qu'un `verify`, sans compte : égalise le temps de réponse d'un compte
        inconnu et d'un mauvais mot de passe."""
        ...


class TokenGenerator(Protocol):
    def new_token(self) -> str:
        """Valeur imprévisible, au moins 256 bits d'aléa."""
        ...


class TokenRepository(Protocol):
    def add(self, token: AccessToken) -> None: ...

    def find(self, token_hash: str) -> AccessToken | None: ...

    def revoke(self, token_hash: str) -> None: ...

    def consume(self, token_hash: str) -> bool:
        """Supprime le jeton et rend True s'il existait : ATOMIQUE, deux appels simultanés sur le
        même jeton ne rendent True qu'une fois (session partielle à usage unique)."""
        ...

    def purge_expired(self, now: datetime) -> None: ...


class LoginAttempts(Protocol):
    """Essais de connexion échoués, par sujet (empreinte du courriel visé)."""

    def reserve(self, attempt_id: str, subject: str, at: datetime, since: datetime) -> int:
        """Enregistre l'essai et rend le nombre d'essais du sujet depuis `since`, celui-ci compris.
        ATOMIQUE par sujet : deux appels simultanés ne peuvent pas rendre le même rang."""
        ...

    def latest(self, subject: str, excluding: str) -> datetime | None:
        """L'instant du dernier essai du sujet, hors l'essai `excluding`."""
        ...

    def remove(self, attempt_id: str) -> None: ...

    def clear(self, subject: str) -> None: ...

    def purge_before(self, before: datetime) -> None: ...


class SecondFactorRepository(Protocol):
    """Au plus un facteur actif et un enrôlement en attente par compte."""

    def active(self, account_id: str) -> SecondFactor | None: ...

    def pending(self, account_id: str) -> SecondFactor | None: ...

    def open_enrolment(self, factor: SecondFactor) -> None:
        """Pose l'enrôlement en attente, à la place de celui qui attendait."""
        ...

    def activate(self, account_id: str, step: int, not_before: datetime, at: datetime) -> bool:
        """Active l'enrôlement en attente ouvert après `not_before`, son pas consommé. ATOMIQUE :
        rend False s'il n'y en a pas, ou si une activation simultanée l'a déjà fait."""
        ...

    def accept_step(self, account_id: str, step: int) -> bool:
        """Retient `step` comme dernier pas accepté s'il dépasse le précédent. ATOMIQUE : un même
        pas n'est accepté qu'une fois (rejeu refusé, même sous concurrence)."""
        ...


class RecoveryCodeRepository(Protocol):
    def replace(self, account_id: str, fingerprints: list[str]) -> None:
        """Les codes du compte deviennent ceux-ci (empreintes), les anciens disparaissent."""
        ...

    def use(self, account_id: str, fingerprint: str, at: datetime) -> bool:
        """Marque le code utilisé s'il ne l'était pas. ATOMIQUE : un code ne sert qu'une fois."""
        ...


class SecretBox(Protocol):
    def chiffrer(self, clair: bytes, donnee_associee: bytes) -> tuple[bytes, str]:
        """Rend (chiffré, identifiant de la clé)."""
        ...

    def dechiffrer(self, chiffre: bytes, cle_id: str, donnee_associee: bytes) -> bytes:
        """Lève SecretIllisible si le chiffré ne se déchiffre pas sous cette donnée associée."""
        ...


class SecondFactorSecrets(Protocol):
    def secret_totp(self) -> bytes: ...

    def code_de_recuperation(self) -> str: ...
