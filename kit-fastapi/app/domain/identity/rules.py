"""Règles de validation des comptes — messages en français."""
from __future__ import annotations

import re
from datetime import datetime, timedelta

from app.domain.text import is_storable

EMAIL_MAX = 254
PASSWORD_MIN = 12
# Borne haute : un mot de passe démesuré ferait travailler le hachage pour rien (déni de service).
PASSWORD_MAX = 128
# Un jeton porteur ne se délivre que depuis une session ouverte il y a moins de cinq minutes
# (contrat commun des kits, foyer#46) : le mot de passe, et le second facteur s'il est exigé,
# viennent d'être présentés. Une session ancienne, ou volée, ne fabrique pas d'accès durable.
RECENT_AUTHENTICATION = timedelta(minutes=5)
# Verrouillage croissant après échecs (mot de passe et second facteur, un seul compteur par
# courriel ; ADR-003 §5) : à partir du 5e échec, 60 s, doublé à chaque échec, plafonné à une heure ;
# les échecs s'oublient 24 h après le dernier.
LOCK_THRESHOLD = 5
LOCK_BASE = timedelta(seconds=60)
LOCK_MAX = timedelta(hours=1)
FAILURE_MEMORY = timedelta(hours=24)
_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


def acceptable_for_login(email: str, password: str) -> bool:
    """Bornes appliquées AVANT tout hachage et tout accès à la base, à la connexion : une valeur
    démesurée ou non stockable ne peut être celle d'aucun compte."""
    return (is_storable(email) and is_storable(password)
            and len(email) <= EMAIL_MAX + 64 and len(password) <= PASSWORD_MAX)


def is_recent(authenticated_at: datetime, now: datetime) -> bool:
    """L'authentification qui a ouvert la session date-t-elle de moins de cinq minutes ?"""
    return now - authenticated_at <= RECENT_AUTHENTICATION


def lock_duration(failures: int) -> timedelta:
    """Attente imposée après `failures` échecs : nulle sous le seuil, puis 60 s, 120 s, 240 s…,
    jamais plus d'une heure."""
    if failures < LOCK_THRESHOLD:
        return timedelta(0)
    doublings = failures - LOCK_THRESHOLD
    if doublings >= 6:  # 60 × 2^6 > 3600 : le plafond, sans calculer de puissance démesurée
        return LOCK_MAX
    return min(LOCK_BASE * (2 ** doublings), LOCK_MAX)


def normalize_email(email: str) -> str:
    return email.strip().lower()


def validate(email: str, password: str) -> list[str]:
    """Retourne la liste d'erreurs (vide si valide)."""
    errors: list[str] = []
    if not is_storable(email) or not is_storable(password):
        return ["Le courriel ou le mot de passe contient un caractère interdit."]
    email = normalize_email(email)
    if not _EMAIL.match(email) or len(email) > EMAIL_MAX:
        errors.append("Le courriel est invalide.")
    if len(password) < PASSWORD_MIN:
        errors.append(f"Le mot de passe doit compter au moins {PASSWORD_MIN} caractères.")
    elif len(password) > PASSWORD_MAX:
        errors.append(f"Le mot de passe ne peut dépasser {PASSWORD_MAX} caractères.")
    return errors
