"""Coffre de clés PostgreSQL (ADR-005) : les clés enveloppées des personnes et le journal des
destructions, dans une base **séparée** de la base métier (`CLES_DATABASE_URL`, schéma
`database/cles/`). Une sauvegarde de la base métier n'emporte donc jamais les clés, et restaurer
l'une ne ressuscite pas l'autre. psycopg seul, une connexion par requête de l'application."""
from __future__ import annotations

from datetime import datetime, timezone

import psycopg

from app.domain.protection.chiffrement import CleEnveloppee
from app.domain.protection.protection import (
    CleId, ClePersonne, Destruction, ProtectionIndisponible,
)


def _cle(row: tuple) -> ClePersonne:
    return ClePersonne(CleId(str(row[0])), CleEnveloppee(bytes(row[1])))


class CoffrePostgres:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    @classmethod
    def ouvrir(cls, dsn: str) -> "CoffrePostgres":
        try:
            return cls(psycopg.connect(dsn, connect_timeout=5))
        except psycopg.OperationalError:
            raise ProtectionIndisponible("coffre de clés injoignable") from None

    def fermer(self) -> None:
        self._conn.close()

    def _lire(self, sql: str, params: tuple) -> list[tuple]:
        try:
            rows = self._conn.execute(sql, params).fetchall()
            self._conn.commit()
            return rows
        except psycopg.OperationalError:
            raise ProtectionIndisponible("coffre de clés injoignable") from None

    def active(self, personne: str) -> ClePersonne | None:
        rows = self._lire("SELECT cle_id, cle_enveloppee FROM cles_personnes WHERE personne_id = %s AND active",
                          (personne,))
        return _cle(rows[0]) if rows else None

    def trouver(self, personne: str, cle_id: CleId) -> ClePersonne | None:
        rows = self._lire("SELECT cle_id, cle_enveloppee FROM cles_personnes WHERE personne_id = %s AND cle_id = %s",
                          (personne, cle_id.valeur))
        return _cle(rows[0]) if rows else None

    def creer_active(self, personne: str, cle: ClePersonne, maintenant: datetime) -> ClePersonne:
        # L'index unique partiel (une active par personne) arbitre deux premières écritures.
        self._lire("INSERT INTO cles_personnes (cle_id, personne_id, cle_enveloppee, active, cree_le) "
                   "VALUES (%s, %s, %s, TRUE, %s) ON CONFLICT DO NOTHING RETURNING cle_id",
                   (cle.id.valeur, personne, bytes(cle.enveloppee), maintenant))
        retenue = self.active(personne)
        if retenue is None:
            raise ProtectionIndisponible("coffre de clés : clé active introuvable après création")
        return retenue

    def remplacer_active(self, personne: str, cle: ClePersonne, maintenant: datetime) -> None:
        try:
            with self._conn.transaction():
                self._conn.execute("UPDATE cles_personnes SET active = FALSE WHERE personne_id = %s AND active",
                                   (personne,))
                self._conn.execute("INSERT INTO cles_personnes (cle_id, personne_id, cle_enveloppee, active, cree_le) "
                                   "VALUES (%s, %s, %s, TRUE, %s)",
                                   (cle.id.valeur, personne, bytes(cle.enveloppee), maintenant))
        except psycopg.OperationalError:
            raise ProtectionIndisponible("coffre de clés injoignable") from None

    def cles(self, personne: str) -> list[CleId]:
        rows = self._lire("SELECT cle_id FROM cles_personnes WHERE personne_id = %s ORDER BY active, cree_le, cle_id",
                          (personne,))
        return [CleId(str(r[0])) for r in rows]

    def detruire(self, personne: str, destruction: Destruction) -> None:
        try:
            with self._conn.transaction():
                self._conn.execute("DELETE FROM cles_personnes WHERE personne_id = %s AND cle_id = %s",
                                   (personne, destruction.cle_id.valeur))
                self._conn.execute("INSERT INTO destructions (cle_id, detruite_le, fin_retention, motif) "
                                   "VALUES (%s, %s, %s, %s) ON CONFLICT (cle_id) DO NOTHING",
                                   (destruction.cle_id.valeur, destruction.detruite_le, destruction.fin_retention,
                                    destruction.motif.value))
        except psycopg.OperationalError:
            raise ProtectionIndisponible("coffre de clés injoignable") from None

    def lot(self, apres: CleId | None, limite: int) -> list[tuple[str, ClePersonne]]:
        rows = self._lire("SELECT personne_id, cle_id, cle_enveloppee FROM cles_personnes "
                          "WHERE cle_id > %s ORDER BY cle_id LIMIT %s",
                          (apres.valeur if apres else "", limite))
        return [(str(r[0]), _cle(r[1:])) for r in rows]

    def reenvelopper(self, personne: str, cle_id: CleId, ancienne: CleEnveloppee, nouvelle: CleEnveloppee) -> bool:
        rows = self._lire("UPDATE cles_personnes SET cle_enveloppee = %s "
                          "WHERE personne_id = %s AND cle_id = %s AND cle_enveloppee = %s RETURNING cle_id",
                          (bytes(nouvelle), personne, cle_id.valeur, bytes(ancienne)))
        return len(rows) == 1

    def rejouer_journal(self) -> int:
        rows = self._lire("SELECT count(*) FROM destructions", ())
        self._lire("DELETE FROM cles_personnes WHERE cle_id IN (SELECT cle_id FROM destructions) RETURNING cle_id", ())
        return int(rows[0][0])

    def purger_journal(self, maintenant: datetime | None = None) -> int:
        rows = self._lire("DELETE FROM destructions WHERE fin_retention < %s RETURNING cle_id",
                          (maintenant or datetime.now(timezone.utc),))
        return len(rows)
