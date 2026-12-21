"""Ce que les DEUX adaptateurs HTTP (FastAPI et Starlette) ont en commun : résolution de
l'identité, contrôle d'origine, cookie de session, traduction des exceptions en codes HTTP,
câblage des cas d'usage. Ne connaît que Starlette (dont FastAPI hérite), jamais FastAPI.

L'identité est résolue ICI, dans la couche HTTP, puis passée aux cas d'usage (ADR-001) :
  - `Authorization: Bearer <jeton>` pour les clients d'API ;
  - sinon le cookie de session du front. Le cookie est une identité AMBIANTE (le navigateur le
    joint tout seul) : sur les méthodes non sûres, l'en-tête `Origin` doit désigner ce site.
  - la session PARTIELLE du second facteur (ADR-003) a son propre cookie, que seules les routes du
    second facteur lisent (`identify_second_factor`) : ailleurs, elle ne vaut rien."""
from __future__ import annotations

import logging
from dataclasses import dataclass
from urllib.parse import urlsplit

from starlette.requests import Request
from starlette.responses import JSONResponse, Response

from app import config
from app.adapter.factory import Persistence, second_factor_box, second_factor_secrets
from app.domain.protection.boite_par_personne import BoiteParPersonne
from app.domain.protection.protection import Protection
from app.adapter.identity.argon2_password_hasher import Argon2PasswordHasher
from app.adapter.identity.random_token_generator import RandomTokenGenerator
from app.adapter.todo.real_clock import RealClock
from app.adapter.todo.uuid_generator import UuidGenerator
from app.application.identity.get_account import GetAccount
from app.application.identity.issue_bearer_token import IssueBearerToken
from app.application.identity.log_in import IssuedToken, LogIn
from app.application.identity.log_out import LogOut
from app.application.identity.register_account import RegisterAccount
from app.application.identity.resolve_identity import ResolveIdentity
from app.application.identity.second_factor import (
    ConfirmSecondFactorEnrolment,
    StartSecondFactorEnrolment,
    VerifySecondFactor,
)
from app.application.protection.effacer_personne import EffacerPersonne
from app.domain.identity import second_factor as sf
from app.domain.identity.account import Account
from app.domain.identity.exceptions import (
    AccountValidationError,
    EmailAlreadyUsedError,
    EnrolmentCodeRejectedError,
    EnrolmentNotOpenError,
    InvalidCredentialsError,
    ReauthenticationRequiredError,
    RegistrationClosedError,
    SecondFactorAlreadyActiveError,
    SecondFactorRejectedError,
    SecondFactorUnavailableError,
    TooManyAttemptsError,
)
from app.domain.identity.current_user import CurrentUser
from app.domain.identity.token import BEARER, ENROLEMENT, MFA, SESSION
from app.domain.protection.protection import ProtectionIndisponible
from app.domain.todo.exceptions import TodoNotFoundError, TodoValidationError

log = logging.getLogger("todo")

# Préfixe `__Host-` : le navigateur n'accepte ce cookie que Secure, sans Domain et sur Path=/ ;
# un autre site du même domaine parent ne peut donc pas en poser un à notre place.
SESSION_COOKIE = "__Host-todo_session"
DEV_SESSION_COOKIE = "todo_session"  # en développement (http), où `__Host-` serait refusé
PREAUTH_COOKIE = "__Host-todo_preauth"  # session partielle du second facteur (ADR-003)
DEV_PREAUTH_COOKIE = "todo_preauth"
UNSAFE_METHODS = frozenset({"POST", "PUT", "PATCH", "DELETE"})


class Unauthenticated(Exception):
    """Aucune identité valide → HTTP 401."""


class OriginRefused(Exception):
    """Requête à cookie venue d'une autre origine → HTTP 403."""


class InvalidBody(Exception):
    """Corps illisible ou champ inconnu (désérialisation stricte) → HTTP 422."""


@dataclass(frozen=True)
class Caller:
    identity: CurrentUser
    token: str  # valeur présentée, pour pouvoir la révoquer à la déconnexion
    kind: str


def cookie_name() -> str:
    return SESSION_COOKIE if config.cookie_secure() else DEV_SESSION_COOKIE


def preauth_cookie_name() -> str:
    return PREAUTH_COOKIE if config.cookie_secure() else DEV_PREAUTH_COOKIE


def _origin_matches(request: Request) -> bool | None:
    """True/False si l'en-tête Origin est là ; None s'il est absent."""
    origin = request.headers.get("origin")
    if origin is None:
        return None
    origin = origin.strip().rstrip("/").lower()
    expected = config.public_origin()
    if expected is not None:
        return origin == expected
    # Sans adresse publique configurée — permis en développement seulement (config.public_origin
    # lève sinon) : l'origine doit viser l'hôte servi.
    return urlsplit(origin).netloc == request.headers.get("host", "").lower()


def refuse_foreign_origin(request: Request) -> None:
    """Routes sans identité (inscription, connexion) : un Origin présent doit être le nôtre."""
    if _origin_matches(request) is False:
        raise OriginRefused()


def require_json(request: Request) -> None:
    """Un corps n'est accepté qu'annoncé en application/json, sur les deux adaptateurs."""
    if request.headers.get("content-length", "0") not in ("", "0") and \
            request.headers.get("content-type", "").split(";")[0].strip().lower() != "application/json":
        raise InvalidBody()


def identify(request: Request, p: Persistence) -> Caller:
    resolve = ResolveIdentity(p.tokens, RealClock(), config.secret_key())
    authorization = request.headers.get("authorization", "")
    if authorization[:7].lower() == "bearer ":
        token = authorization[7:].strip()
        identity = resolve.execute(token, BEARER)
        if identity is None:
            raise Unauthenticated()
        return Caller(identity, token, BEARER)
    token = request.cookies.get(cookie_name(), "")
    if not token:
        raise Unauthenticated()
    if request.method in UNSAFE_METHODS and _origin_matches(request) is not True:
        raise OriginRefused()
    identity = resolve.execute(token, SESSION)
    if identity is None:
        raise Unauthenticated()
    return Caller(identity, token, SESSION)


def identify_second_factor(request: Request, p: Persistence, kinds: tuple[str, ...],
                           session_allowed: bool) -> Caller:
    """Routes du second facteur : la session partielle (cookie propre) d'un des types `kinds`, ou,
    si `session_allowed`, la session complète (enrôlement depuis un compte connecté). Jamais un
    jeton porteur. Toujours en POST : l'origine est contrôlée comme pour la session."""
    partial = request.cookies.get(preauth_cookie_name(), "")
    session = request.cookies.get(cookie_name(), "") if session_allowed else ""
    if not partial and not session:
        raise Unauthenticated()
    if _origin_matches(request) is not True:
        raise OriginRefused()
    resolve = ResolveIdentity(p.tokens, RealClock(), config.secret_key())
    if partial:
        for kind in kinds:
            identity = resolve.execute(partial, kind)
            if identity is not None:
                return Caller(identity, partial, kind)
    if session:
        identity = resolve.execute(session, SESSION)
        if identity is not None:
            return Caller(identity, session, SESSION)
    raise Unauthenticated()


# --- Câblage des cas d'usage d'identité (les mêmes pour les deux adaptateurs) ---

def register(p: Persistence, email: str, password: str) -> Account:
    return RegisterAccount(p.accounts, Argon2PasswordHasher(), RealClock(), UuidGenerator(),
                           registration_open=config.registration_open()).execute(email, password)


def second_factor_required_for(account: Account) -> bool:
    """CROCHET DU PROJET (ADR-003 §6) : rendre vrai pour les comptes qui doivent présenter un second
    facteur même quand l'instance le règle `facultatif` (un rôle d'administration, par exemple).
    Le kit n'a pas de rôle : aucun compte."""
    return False


def _box(p: Persistence):
    """Sous `par-personne`, le secret TOTP passe par le Chiffreur, sous la clé de sa personne
    (ADR-005 §10) ; la clé d'instance, si elle est donnée, ne sert plus qu'à relire les secrets
    enrôlés avant. Sous `clair`, la clé d'instance `TODO_MFA_KEY` (ADR-003)."""
    ancienne = second_factor_box(config.mfa_keys())
    if p.protecteur is not None and p.protecteur.niveau is Protection.PAR_PERSONNE:
        return BoiteParPersonne(p.protecteur, ancienne)
    return ancienne


def log_in(p: Persistence, email: str, password: str) -> IssuedToken:
    return LogIn(p.accounts, Argon2PasswordHasher(), p.tokens, p.attempts, RandomTokenGenerator(),
                 RealClock(), UuidGenerator(), config.secret_key(), factors=p.factors,
                 setting=config.second_factor_setting(),
                 required_for=second_factor_required_for).execute(email, password, config.session_ttl())


def login_view(issued: IssuedToken, email: str) -> dict:
    return {"id": issued.account_id, "email": email.strip().lower(), "step": issued.step}


def start_enrolment(p: Persistence, caller: Caller) -> dict:
    return StartSecondFactorEnrolment(p.accounts, p.factors, _box(p), second_factor_secrets(),
                                      RealClock()).execute(caller.identity)


def confirm_enrolment(p: Persistence, caller: Caller, code: str) -> tuple[dict, IssuedToken]:
    codes, issued = ConfirmSecondFactorEnrolment(
        p.accounts, p.factors, p.recovery, _box(p), second_factor_secrets(), p.tokens, p.attempts,
        RandomTokenGenerator(), RealClock(), UuidGenerator(), config.secret_key(),
    ).execute(caller.identity, caller.token, code, config.session_ttl())
    return {"recoveryCodes": codes}, issued


def verify_second_factor(p: Persistence, caller: Caller, code: str) -> IssuedToken:
    return VerifySecondFactor(p.accounts, p.factors, p.recovery, _box(p), p.tokens, p.attempts,
                              RandomTokenGenerator(), RealClock(), UuidGenerator(),
                              config.secret_key()).execute(caller.identity, caller.token, code,
                                                           config.session_ttl())


VERIFY_KINDS = (MFA,)
ENROLMENT_KINDS = (ENROLEMENT,)


def issue_token(p: Persistence, caller: Caller) -> IssuedToken:
    """Jeton porteur : depuis une session de navigateur récente seulement. Un jeton porteur n'en
    délivre pas d'autre (foyer#46)."""
    if caller.kind != SESSION:
        raise ReauthenticationRequiredError("Reconnexion requise.")
    return IssueBearerToken(p.tokens, RandomTokenGenerator(), RealClock(),
                            config.secret_key()).execute(caller.token, config.bearer_ttl())


def erase_account(p: Persistence, caller: Caller, confirmation: str) -> dict:
    """Droit à l'effacement (ADR-005 §5) : depuis une session de navigateur seulement, jamais par un
    jeton porteur, et avec la phrase de confirmation. D'abord les clés de la personne, puis le
    compte et ce qui en dépend."""
    if caller.kind != SESSION:
        raise ReauthenticationRequiredError("Reconnexion requise.")
    if p.protecteur is None:
        raise ProtectionIndisponible("protection non composée")
    EffacerPersonne(p.accounts, p.protecteur).execute(caller.identity.id(), confirmation)
    return {"erased": True}


def log_out(p: Persistence, caller: Caller) -> dict:
    return LogOut(p.tokens, config.secret_key()).execute(caller.token)


def account_view(p: Persistence, identity: CurrentUser) -> dict:
    account = GetAccount(p.accounts).execute(identity)
    if account is None:
        raise Unauthenticated()
    return account.to_view()


def token_view(issued: IssuedToken) -> dict:
    return {"token": issued.value, "tokenType": "Bearer", "expiresAt": issued.expires_at.isoformat()}


def set_session_cookie(response: Response, issued: IssuedToken) -> None:
    """Session complète : son cookie ; session partielle : le cookie du second facteur. L'autre
    est effacé, pour ne jamais laisser une session d'avant à côté de la nouvelle."""
    partial = issued.step != sf.ETAPE_COMPLETE
    name = preauth_cookie_name() if partial else cookie_name()
    ttl = min(config.session_ttl(), sf.SESSION_PARTIELLE) if partial else config.session_ttl()
    response.set_cookie(name, issued.value, max_age=int(ttl.total_seconds()),
                        path="/", secure=config.cookie_secure(), httponly=True, samesite="strict")
    response.delete_cookie(cookie_name() if partial else preauth_cookie_name(), path="/",
                           secure=config.cookie_secure(), httponly=True, samesite="strict")


def clear_session_cookie(response: Response) -> None:
    for name in (cookie_name(), preauth_cookie_name()):
        response.delete_cookie(name, path="/", secure=config.cookie_secure(), httponly=True, samesite="strict")


def health_view(status: str) -> dict:
    return {"status": status, "secondFactor": config.second_factor_setting()}


# --- Traduction exceptions → HTTP (seule couche qui connaît les codes) ---

GENERIC_ERROR = {"error": "Erreur interne."}


def _json(status: int, payload: dict, headers: dict | None = None) -> JSONResponse:
    return JSONResponse(payload, status_code=status, headers=headers)


async def _internal(_: Request, exc: Exception) -> JSONResponse:
    # Réponse générique : ni trace, ni message du pilote, ni identifiant. Le détail va au journal.
    return _json(500, GENERIC_ERROR)


EXCEPTION_HANDLERS = {
    TodoValidationError: lambda _, e: _json(400, {"errors": e.errors}),
    AccountValidationError: lambda _, e: _json(400, {"errors": e.errors}),
    Unauthenticated: lambda _, e: _json(401, {"error": "Authentification requise."},
                                        {"WWW-Authenticate": "Bearer"}),
    InvalidCredentialsError: lambda _, e: _json(401, {"error": "Identifiants invalides."}),
    ReauthenticationRequiredError: lambda _, e: _json(401, {"error": "Reconnexion requise."},
                                                      {"WWW-Authenticate": "Bearer"}),
    OriginRefused: lambda _, e: _json(403, {"error": "Origine refusée."}),
    RegistrationClosedError: lambda _, e: _json(403, {"error": "Inscription fermée."}),
    TodoNotFoundError: lambda _, e: _json(404, {"error": "Tâche introuvable."}),
    EmailAlreadyUsedError: lambda _, e: _json(409, {"error": "Ce courriel est déjà utilisé."}),
    InvalidBody: lambda _, e: _json(422, {"error": "Corps invalide."}),
    SecondFactorRejectedError: lambda _, e: _json(401, {"error": "Code invalide."}),
    SecondFactorAlreadyActiveError: lambda _, e: _json(409, {"error": "Un second facteur est déjà actif."}),
    EnrolmentNotOpenError: lambda _, e: _json(409, {"error": "Aucun enrôlement en attente."}),
    SecondFactorUnavailableError: lambda _, e: _json(409, {"error": "Second facteur indisponible."}),
    EnrolmentCodeRejectedError: lambda _, e: _json(422, {"error": "Code invalide."}),
    ProtectionIndisponible: lambda _, e: _json(503, {"error": "Service de clés indisponible."}),
    TooManyAttemptsError: lambda _, e: _json(429, {"error": "Trop d'essais. Réessayez plus tard."},
                                             {"Retry-After": str(e.retry_after)}),
    Exception: _internal,
}
