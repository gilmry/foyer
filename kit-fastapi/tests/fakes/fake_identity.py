"""Doubles in-memory des ports d'identité (aucune DB, aucun Argon2)."""
from __future__ import annotations

from dataclasses import replace
from datetime import datetime

from app.domain.identity.account import Account
from app.domain.identity.second_factor import SecondFactor, SecretIllisible
from app.domain.identity.token import AccessToken


class FakeAccountRepository:
    def __init__(self) -> None:
        self.by_id: dict[str, Account] = {}
        self.externes: dict[tuple[str, str], str] = {}

    def find_by_email(self, email: str) -> Account | None:
        # Comptes internes seulement : un compte délégué n'est jamais trouvé par son courriel.
        delegues = set(self.externes.values())
        return next((a for a in self.by_id.values() if a.email == email and a.id not in delegues), None)

    def find_by_external(self, issuer: str, subject: str) -> Account | None:
        account_id = self.externes.get((issuer, subject))
        return None if account_id is None else self.by_id.get(account_id)

    def add_external(self, account: Account, issuer: str, subject: str) -> bool:
        if (issuer, subject) in self.externes:
            return False
        self.externes[(issuer, subject)] = account.id
        self.by_id[account.id] = account
        return True

    def find(self, account_id: str) -> Account | None:
        return self.by_id.get(account_id)

    def add(self, account: Account) -> bool:
        if self.find_by_email(account.email) is not None:
            return False
        self.by_id[account.id] = account
        return True

    def delete(self, account_id: str) -> bool:
        return self.by_id.pop(account_id, None) is not None


class FakePasswordHasher:
    """Hachage reconnaissable et NON réversible à l'œil : suffit à prouver qu'on ne stocke pas le clair."""

    def __init__(self) -> None:
        self.dummy_calls = 0
        self.dummy_passwords: list[str] = []

    def hash(self, password: str) -> str:
        return "fake$" + password[::-1].encode("utf-8").hex()

    def verify(self, password_hash: str, password: str) -> bool:
        return password_hash == self.hash(password)

    def dummy_verify(self, password: str) -> None:
        self.dummy_calls += 1
        self.dummy_passwords.append(password)


class FakeTokenGenerator:
    def __init__(self) -> None:
        self._seq = 0

    def new_token(self) -> str:
        self._seq += 1
        return f"jeton-clair-{self._seq}"


class FakeTokenRepository:
    def __init__(self) -> None:
        self.by_hash: dict[str, AccessToken] = {}

    def add(self, token: AccessToken) -> None:
        self.by_hash[token.token_hash] = token

    def find(self, token_hash: str) -> AccessToken | None:
        return self.by_hash.get(token_hash)

    def revoke(self, token_hash: str) -> None:
        self.by_hash.pop(token_hash, None)

    def consume(self, token_hash: str) -> bool:
        return self.by_hash.pop(token_hash, None) is not None

    def purge_expired(self, now: datetime) -> None:
        self.by_hash = {h: t for h, t in self.by_hash.items() if not t.is_expired(now)}


class FakeLoginAttempts:
    def __init__(self) -> None:
        self.rows: list[tuple[str, str, datetime]] = []

    def reserve(self, attempt_id: str, subject: str, at: datetime, since: datetime) -> int:
        self.rows.append((attempt_id, subject, at))
        return sum(1 for _, s, t in self.rows if s == subject and t > since)

    def latest(self, subject: str, excluding: str):
        return max((t for i, s, t in self.rows if s == subject and i != excluding), default=None)

    def remove(self, attempt_id: str) -> None:
        self.rows = [r for r in self.rows if r[0] != attempt_id]

    def clear(self, subject: str) -> None:
        self.rows = [r for r in self.rows if r[1] != subject]

    def purge_before(self, before: datetime) -> None:
        self.rows = [r for r in self.rows if r[2] > before]


class FakeSecondFactorRepository:
    def __init__(self) -> None:
        self.rows: dict[tuple[str, bool], SecondFactor] = {}

    def active(self, account_id: str):
        return self.rows.get((account_id, True))

    def pending(self, account_id: str):
        return self.rows.get((account_id, False))

    def open_enrolment(self, factor: SecondFactor) -> None:
        self.rows[(factor.account_id, False)] = factor

    def activate(self, account_id: str, step: int, not_before, at) -> bool:
        attente = self.rows.get((account_id, False))
        if attente is None or attente.cree_le <= not_before or (account_id, True) in self.rows:
            return False
        del self.rows[(account_id, False)]
        self.rows[(account_id, True)] = replace(attente, actif=True, dernier_pas=step)
        return True

    def accept_step(self, account_id: str, step: int) -> bool:
        actif = self.rows.get((account_id, True))
        if actif is None or (actif.dernier_pas is not None and actif.dernier_pas >= step):
            return False
        self.rows[(account_id, True)] = replace(actif, dernier_pas=step)
        return True


class FakeRecoveryCodeRepository:
    def __init__(self) -> None:
        self.codes: dict[str, tuple[str, object]] = {}

    def replace(self, account_id: str, fingerprints: list[str]) -> None:
        self.codes = {h: v for h, v in self.codes.items() if v[0] != account_id}
        self.codes.update({f: (account_id, None) for f in fingerprints})

    def use(self, account_id: str, fingerprint: str, at) -> bool:
        if self.codes.get(fingerprint) != (account_id, None):
            return False
        self.codes[fingerprint] = (account_id, at)
        return True


class FakeSecretBox:
    """Chiffrement de jeu, LIÉ à la donnée associée comme le vrai : rien de lisible en base."""

    cle_id = "cle-de-test"

    def chiffrer(self, clair: bytes, donnee_associee: bytes) -> tuple[bytes, str]:
        return b"chiffre:" + donnee_associee + b":" + bytes(b ^ 0x5A for b in clair) + b"x" * 32, self.cle_id

    def dechiffrer(self, chiffre: bytes, cle_id: str, donnee_associee: bytes) -> bytes:
        prefixe = b"chiffre:" + donnee_associee + b":"
        if cle_id != self.cle_id or not chiffre.startswith(prefixe):
            raise SecretIllisible()
        return bytes(b ^ 0x5A for b in chiffre[len(prefixe):-32])


class FakeSecondFactorSecrets:
    def __init__(self) -> None:
        self._seq = 0

    def secret_totp(self) -> bytes:
        self._seq += 1
        return bytes([self._seq]) * 20

    def code_de_recuperation(self) -> str:
        from app.domain.identity.second_factor import ALPHABET, LONGUEUR_CODE
        self._seq += 1
        n, code = self._seq, ""
        for _ in range(LONGUEUR_CODE):
            n, r = divmod(n, len(ALPHABET))
            code = ALPHABET[r] + code
        return code
