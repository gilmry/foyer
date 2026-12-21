"""Persistance de l'identité — option CQRS (SQL pur, psycopg) : comptes, jetons, essais.
(Second facteur : `cqrs_second_factor_store.py`.)
Implémente les ports AccountStore (formes stockées, ADR-005 §9), TokenRepository et LoginAttempts."""
from __future__ import annotations

from datetime import datetime

import psycopg

from app.domain.identity.account import Account
from app.domain.identity.token import AccessToken


class CqrsAccountRepository:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def _one(self, where: str, value: str) -> Account | None:
        with self._conn.cursor() as cur:
            cur.execute(f"SELECT id, email, password_hash, created_at FROM accounts WHERE {where} = %s", (value,))
            row = cur.fetchone()
        self._conn.commit()
        return Account(id=row[0], email=row[1], password_hash=row[2], created_at=row[3]) if row else None

    def find_by_index(self, email_index: str) -> Account | None:
        return self._one("email_index", email_index)

    def find(self, account_id: str) -> Account | None:
        return self._one("id", account_id)

    def add(self, account: Account, email_index: str) -> bool:
        with self._conn.cursor() as cur:
            cur.execute(
                "INSERT INTO accounts (id, email, email_index, password_hash, created_at) "
                "VALUES (%s, %s, %s, %s, %s) ON CONFLICT (email_index) DO NOTHING",
                (account.id, account.email, email_index, account.password_hash, account.created_at),
            )
            added = cur.rowcount == 1
        self._conn.commit()
        return added

    def find_by_external(self, issuer: str, subject: str) -> Account | None:
        with self._conn.cursor() as cur:
            cur.execute("SELECT id, email, password_hash, created_at FROM accounts "
                        "WHERE external_issuer = %s AND external_subject = %s", (issuer, subject))
            row = cur.fetchone()
        self._conn.commit()
        return Account(id=row[0], email=row[1], password_hash=row[2], created_at=row[3]) if row else None

    def add_external(self, account: Account, issuer: str, subject: str) -> bool:
        # Ni mot de passe ni index : le compte délégué ne rencontre jamais un compte interne.
        with self._conn.cursor() as cur:
            cur.execute(
                "INSERT INTO accounts (id, email, email_index, password_hash, external_issuer, external_subject, "
                "created_at) VALUES (%s, %s, NULL, NULL, %s, %s, %s) "
                "ON CONFLICT (external_issuer, external_subject) DO NOTHING",
                (account.id, account.email, issuer, subject, account.created_at),
            )
            added = cur.rowcount == 1
        self._conn.commit()
        return added

    def set_email(self, account_id: str, email_index: str | None, email: str) -> None:
        with self._conn.cursor() as cur:
            cur.execute("UPDATE accounts SET email = %s, email_index = %s WHERE id = %s", (email, email_index, account_id))
        self._conn.commit()

    def index_of(self, account_id: str) -> str | None:
        with self._conn.cursor() as cur:
            cur.execute("SELECT email_index FROM accounts WHERE id = %s", (account_id,))
            row = cur.fetchone()
        self._conn.commit()
        return row[0] if row else None

    def delete(self, account_id: str) -> bool:
        # Les clés étrangères suppriment en cascade sessions, jetons, second facteur et todos.
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM accounts WHERE id = %s", (account_id,))
            deleted = cur.rowcount == 1
        self._conn.commit()
        return deleted


class CqrsTokenRepository:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, token: AccessToken) -> None:
        with self._conn.cursor() as cur:
            cur.execute(
                "INSERT INTO auth_tokens (token_hash, account_id, kind, created_at, expires_at) "
                "VALUES (%s, %s, %s, %s, %s)",
                (token.token_hash, token.account_id, token.kind, token.created_at, token.expires_at),
            )
        self._conn.commit()

    def find(self, token_hash: str) -> AccessToken | None:
        with self._conn.cursor() as cur:
            cur.execute(
                "SELECT token_hash, account_id, kind, created_at, expires_at FROM auth_tokens "
                "WHERE token_hash = %s",
                (token_hash,),
            )
            row = cur.fetchone()
        self._conn.commit()
        if not row:
            return None
        return AccessToken(token_hash=row[0], account_id=row[1], kind=row[2], created_at=row[3], expires_at=row[4])

    def revoke(self, token_hash: str) -> None:
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM auth_tokens WHERE token_hash = %s", (token_hash,))
        self._conn.commit()

    def consume(self, token_hash: str) -> bool:
        # Un seul DELETE : deux transactions simultanées ne suppriment la ligne qu'une fois.
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM auth_tokens WHERE token_hash = %s", (token_hash,))
            consumed = cur.rowcount == 1
        self._conn.commit()
        return consumed

    def purge_expired(self, now: datetime) -> None:
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM auth_tokens WHERE expires_at <= %s", (now,))
        self._conn.commit()


class CqrsLoginAttempts:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def reserve(self, attempt_id: str, subject: str, at: datetime, since: datetime) -> int:
        # Une seule transaction, sérialisée par sujet (verrou consultatif relâché au commit) :
        # l'insertion et le comptage ne peuvent pas s'entrelacer avec ceux d'une autre requête.
        with self._conn.cursor() as cur:
            cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", (subject,))
            cur.execute(
                "INSERT INTO login_attempts (id, subject, attempted_at) VALUES (%s, %s, %s)",
                (attempt_id, subject, at),
            )
            cur.execute(
                "SELECT COUNT(*) FROM login_attempts WHERE subject = %s AND attempted_at > %s",
                (subject, since),
            )
            count = int(cur.fetchone()[0])
        self._conn.commit()
        return count

    def latest(self, subject: str, excluding: str) -> datetime | None:
        with self._conn.cursor() as cur:
            cur.execute("SELECT MAX(attempted_at) FROM login_attempts WHERE subject = %s AND id <> %s",
                        (subject, excluding))
            row = cur.fetchone()
        self._conn.commit()
        return row[0] if row else None

    def remove(self, attempt_id: str) -> None:
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM login_attempts WHERE id = %s", (attempt_id,))
        self._conn.commit()

    def clear(self, subject: str) -> None:
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM login_attempts WHERE subject = %s", (subject,))
        self._conn.commit()

    def purge_before(self, before: datetime) -> None:
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM login_attempts WHERE attempted_at <= %s", (before,))
        self._conn.commit()
