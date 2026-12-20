"""Cas d'usage : réenvelopper les clés des personnes après une rotation de la clé maîtresse
(ADR-005 §6.2).

Chaque clé de personne est réenveloppée sous la version courante, **par OpenBao** (`rewrap`), sans
jamais exister en clair hors du coffre. Par lots, rejouable ; une clé détruite ou renouvelée
pendant le passage n'est pas ressuscitée. Le bilan donne la plus ancienne version encore en usage :
la valeur que l'opérateur peut ensuite poser en `min_decryption_version`."""
from __future__ import annotations

from dataclasses import dataclass

from app.domain.protection.chiffrement import Chiffreur, ChiffrementError
from app.domain.protection.protection import CleId, CoffreDeCles, traduire


@dataclass
class Reenveloppe:
    cles: int = 0
    reenveloppees: int = 0
    version_min: int | None = None
    version_max: int | None = None


class ReenvelopperCles:
    def __init__(self, chiffreur: Chiffreur, coffre: CoffreDeCles, lot: int = 500) -> None:
        self._chiffreur = chiffreur
        self._coffre = coffre
        self._lot = max(1, lot)

    def execute(self) -> Reenveloppe:
        bilan = Reenveloppe()
        apres: CleId | None = None
        while True:
            lot = self._coffre.lot(apres, self._lot)
            if not lot:
                return bilan
            apres = lot[-1][1].id
            for personne, cle in lot:
                bilan.cles += 1
                retenue = cle.enveloppee
                try:
                    nouvelle = self._chiffreur.reenvelopper(cle.enveloppee)
                except ChiffrementError as exc:
                    raise traduire(exc) from None
                if nouvelle is not None and self._coffre.reenvelopper(personne, cle.id, cle.enveloppee, nouvelle):
                    self._chiffreur.oublier(cle.enveloppee)
                    bilan.reenveloppees += 1
                    retenue = nouvelle
                v = retenue.version_maitresse()
                if v is not None:
                    bilan.version_min = v if bilan.version_min is None else min(bilan.version_min, v)
                    bilan.version_max = v if bilan.version_max is None else max(bilan.version_max, v)
