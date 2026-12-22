"""Second facteur — option ORM (SQLAlchemy) : mêmes ports que cqrs_second_factor_store.py. Chaque
consommation est UN ordre conditionnel (rowcount) : un seul succès sous concurrence."""
from __future__ import annotations

from datetime import datetime

from sqlalchemy import and_, delete, exists, select, update
from sqlalchemy.orm import Session, aliased

from app.adapter.orm_models import RecoveryCodeModel, SecondFactorModel
from app.domain.identity.second_factor import SecondFactor


def _facteur(row: SecondFactorModel | None) -> SecondFactor | None:
    if row is None:
        return None
    return SecondFactor(account_id=row.account_id, secret_chiffre=bytes(row.secret_encrypted), cle_id=row.key_id,
                        dernier_pas=row.last_step, actif=row.active, cree_le=row.created_at)


class OrmSecondFactorRepository:
    def __init__(self, session: Session) -> None:
        self._s = session

    def _un(self, account_id: str, active: bool) -> SecondFactor | None:
        found = _facteur(self._s.scalars(select(SecondFactorModel).where(
            SecondFactorModel.account_id == account_id, SecondFactorModel.active == active)).first())
        self._s.commit()
        return found

    def active(self, account_id: str) -> SecondFactor | None:
        return self._un(account_id, True)

    def pending(self, account_id: str) -> SecondFactor | None:
        return self._un(account_id, False)

    def open_enrolment(self, factor: SecondFactor) -> None:
        self._s.execute(delete(SecondFactorModel).where(SecondFactorModel.account_id == factor.account_id,
                                                        SecondFactorModel.active.is_(False)))
        self._s.add(SecondFactorModel(account_id=factor.account_id, active=False, secret_encrypted=factor.secret_chiffre,
                                      key_id=factor.cle_id, last_step=None, created_at=factor.cree_le,
                                      activated_at=None))
        self._s.commit()

    def activate(self, account_id: str, step: int, not_before: datetime, at: datetime) -> bool:
        autre = aliased(SecondFactorModel)
        done = self._s.execute(
            update(SecondFactorModel)
            .where(SecondFactorModel.account_id == account_id, SecondFactorModel.active.is_(False),
                   SecondFactorModel.created_at > not_before,
                   ~exists().where(and_(autre.account_id == account_id, autre.active.is_(True))))
            .values(active=True, activated_at=at, last_step=step)
            .execution_options(synchronize_session=False)).rowcount == 1
        self._s.commit()
        return done

    def accept_step(self, account_id: str, step: int) -> bool:
        done = self._s.execute(
            update(SecondFactorModel)
            .where(SecondFactorModel.account_id == account_id, SecondFactorModel.active.is_(True),
                   (SecondFactorModel.last_step.is_(None)) | (SecondFactorModel.last_step < step))
            .values(last_step=step).execution_options(synchronize_session=False)).rowcount == 1
        self._s.commit()
        return done


class OrmRecoveryCodeRepository:
    def __init__(self, session: Session) -> None:
        self._s = session

    def replace(self, account_id: str, fingerprints: list[str]) -> None:
        self._s.execute(delete(RecoveryCodeModel).where(RecoveryCodeModel.account_id == account_id))
        self._s.add_all([RecoveryCodeModel(code_hash=f, account_id=account_id, used_at=None) for f in fingerprints])
        self._s.commit()

    def use(self, account_id: str, fingerprint: str, at: datetime) -> bool:
        done = self._s.execute(
            update(RecoveryCodeModel)
            .where(RecoveryCodeModel.code_hash == fingerprint, RecoveryCodeModel.account_id == account_id,
                   RecoveryCodeModel.used_at.is_(None))
            .values(used_at=at).execution_options(synchronize_session=False)).rowcount == 1
        self._s.commit()
        return done
