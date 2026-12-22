"""Exceptions du domaine d'identité — traduites en codes HTTP par l'adaptateur."""
from __future__ import annotations


class AccountValidationError(Exception):
    """Courriel ou mot de passe violant une règle → HTTP 400."""

    def __init__(self, errors: list[str]) -> None:
        self.errors = errors
        super().__init__(" ".join(errors))


class EmailAlreadyUsedError(Exception):
    """Un compte porte déjà ce courriel → HTTP 409."""


class RegistrationClosedError(Exception):
    """L'inscription est fermée sur cette instance → HTTP 403."""


class InvalidCredentialsError(Exception):
    """Compte inconnu OU mauvais mot de passe : volontairement indistinguables → HTTP 401."""


class TooManyAttemptsError(Exception):
    """Trop d'essais échoués pour ce courriel (mot de passe ou second facteur) → HTTP 429, avec
    l'attente restante en secondes (`Retry-After`)."""

    def __init__(self, message: str = "Trop d'essais. Réessayez plus tard.", retry_after: int = 60) -> None:
        self.retry_after = retry_after
        super().__init__(message)


class ReauthenticationRequiredError(Exception):
    """L'opération exige une authentification récente (jeton porteur) : la session présentée est
    trop ancienne, ou n'est pas une session → HTTP 401."""


class SecondFactorRejectedError(Exception):
    """Code du second facteur faux, déjà utilisé, ou session partielle déjà consommée → HTTP 401."""


class EnrolmentCodeRejectedError(Exception):
    """Code faux à la confirmation de l'enrôlement : le facteur reste inactif → HTTP 422."""


class EnrolmentNotOpenError(Exception):
    """Aucun enrôlement en attente (jamais ouvert, échu, ou déjà confirmé) → HTTP 409."""


class SecondFactorAlreadyActiveError(Exception):
    """Le compte a déjà un second facteur actif : le remplacer passe par l'opérateur → HTTP 409."""


class SecondFactorUnavailableError(Exception):
    """Le second facteur est suspendu sur cette instance (aucune clé) → HTTP 409."""
