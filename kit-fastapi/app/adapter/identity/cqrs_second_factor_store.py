"""Second facteur — option CQRS (SQL pur, psycopg) : facteurs et codes de récupération.
Chaque consommation est UN ordre SQL conditionnel : deux requêtes simultanées n'en font réussir
qu'une (rowcount)."""
from __future__ import annotations

from datetime import datetime

import psycopg

from app.domain.identity.second_factor import SecondFactor


def _facteur(row) -> SecondFactor | None:
    if row is None:
        return None
    return SecondFactor(account_id=row[0], secret_chiffre=bytes(row[1]), cle_id=row[2], dernier_pas=row[3],
                        actif=row[4], cree_le=row[5])


class CqrsSecondFactorRepository:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def _un(self, account_id: str, active: bool) -> SecondFactor | None:
        with self._conn.cursor() as cur:
            cur.execute("SELECT account_id, secret_encrypted, key_id, last_step, active, created_at "
                        "FROM second_factors WHERE account_id = %s AND active = %s",
                        (account_id, active))
            row = cur.fetchone()
        self._conn.commit()
        return _facteur(row)

    def active(self, account_id: str) -> SecondFactor | None:
        return self._un(account_id, True)

    def pending(self, account_id: str) -> SecondFactor | None:
        return self._un(account_id, False)

    def open_enrolment(self, factor: SecondFactor) -> None:
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM second_factors WHERE account_id = %s AND active = FALSE", (factor.account_id,))
            cur.execute("INSERT INTO second_factors (account_id, active, secret_encrypted, key_id, last_step, created_at, "
                        "activated_at) VALUES (%s, FALSE, %s, %s, NULL, %s, NULL)",
                        (factor.account_id, factor.secret_chiffre, factor.cle_id, factor.cree_le))
        self._conn.commit()

    def activate(self, account_id: str, step: int, not_before: datetime, at: datetime) -> bool:
        with self._conn.cursor() as cur:
            cur.execute("UPDATE second_factors SET active = TRUE, activated_at = %s, last_step = %s "
                        "WHERE account_id = %s AND active = FALSE AND created_at > %s "
                        "AND NOT EXISTS (SELECT 1 FROM second_factors a WHERE a.account_id = %s AND a.active)",
                        (at, step, account_id, not_before, account_id))
            done = cur.rowcount == 1
        self._conn.commit()
        return done

    def accept_step(self, account_id: str, step: int) -> bool:
        with self._conn.cursor() as cur:
            cur.execute("UPDATE second_factors SET last_step = %s WHERE account_id = %s AND active "
                        "AND (last_step IS NULL OR last_step < %s)", (step, account_id, step))
            done = cur.rowcount == 1
        self._conn.commit()
        return done


class CqrsRecoveryCodeRepository:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def replace(self, account_id: str, fingerprints: list[str]) -> None:
        with self._conn.cursor() as cur:
            cur.execute("DELETE FROM recovery_codes WHERE account_id = %s", (account_id,))
            cur.executemany("INSERT INTO recovery_codes (code_hash, account_id, used_at) VALUES (%s, %s, NULL)",
                            [(f, account_id) for f in fingerprints])
        self._conn.commit()

    def use(self, account_id: str, fingerprint: str, at: datetime) -> bool:
        with self._conn.cursor() as cur:
            cur.execute("UPDATE recovery_codes SET used_at = %s WHERE code_hash = %s AND account_id = %s "
                        "AND used_at IS NULL", (at, fingerprint, account_id))
            done = cur.rowcount == 1
        self._conn.commit()
        return done
