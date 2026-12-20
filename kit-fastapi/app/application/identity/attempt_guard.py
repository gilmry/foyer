"""Verrouillage croissant après échecs, partagé par le mot de passe et le second facteur (foyer#46).

Par courriel (son empreinte, jamais le courriel) : à partir du cinquième échec, tout essai est
refusé pendant 60 s ; chaque échec suivant double l'attente, plafonnée à une heure. Les échecs
sont oubliés 24 h après le dernier, ou effacés par une connexion complète.

L'essai est RÉSERVÉ avant toute vérification : enregistré et compté d'un seul geste atomique par
sujet, il reçoit son rang. Compter d'abord et enregistrer après le hachage laisserait N requêtes
simultanées lire toutes un compteur sous le seuil. Un essai refusé est retiré : il ne prolonge pas
le verrouillage."""
from __future__ import annotations

import math
from datetime import datetime

from app.application.identity.fingerprint import fingerprint
from app.domain.identity import rules
from app.domain.identity.exceptions import TooManyAttemptsError
from app.domain.identity.ports import LoginAttempts
from app.domain.todo.id_generator import IdGenerator


def subject_of(secret_key: str, email: str) -> str:
    return fingerprint(secret_key, "essai:" + rules.normalize_email(email))


class AttemptGuard:
    def __init__(self, attempts: LoginAttempts, ids: IdGenerator) -> None:
        self._attempts = attempts
        self._ids = ids

    def reserve(self, subject: str, now: datetime) -> str:
        """Réserve un essai et rend son identifiant ; lève TooManyAttemptsError (avec l'attente)
        si le sujet est verrouillé."""
        self._attempts.purge_before(now - rules.FAILURE_MEMORY)
        attempt_id = self._ids.uuid()
        previous = self._attempts.reserve(attempt_id, subject, now, now - rules.FAILURE_MEMORY) - 1
        if previous >= rules.LOCK_THRESHOLD:
            last = self._attempts.latest(subject, attempt_id)
            end = (last or now) + rules.lock_duration(previous)
            if end > now:
                self._attempts.remove(attempt_id)
                raise TooManyAttemptsError("Trop d'essais. Réessayez plus tard.",
                                           retry_after=max(1, math.ceil((end - now).total_seconds())))
        return attempt_id

    def release(self, attempt_id: str) -> None:
        """L'essai n'était pas un échec, mais l'authentification n'est pas finie : il ne compte
        plus, les échecs antérieurs restent."""
        self._attempts.remove(attempt_id)

    def success(self, subject: str) -> None:
        self._attempts.clear(subject)
