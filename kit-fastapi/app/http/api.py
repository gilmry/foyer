"""Adaptateur HTTP FastAPI — câble les routes REST vers les cas d'usage ; SEUL fichier qui connaît
FastAPI. Source du contrat OpenAPI (schémas de sécurité compris). Sert aussi le front (public/).

Identité : résolue ici par la dépendance `caller` (cookie de session ou jeton porteur, voir
app/http/common.py), puis PASSÉE aux cas d'usage. Aucun `Depends` ne descend dans l'application."""
from __future__ import annotations

import os
from collections.abc import Iterator
from pathlib import Path
from typing import Annotated

from fastapi import Depends, FastAPI, Query, Request, Response, Security
from fastapi.exceptions import RequestValidationError
from fastapi.responses import RedirectResponse
from fastapi.security import APIKeyCookie, HTTPBearer
from fastapi.staticfiles import StaticFiles

from app.adapter import factory
from app.adapter.factory import Persistence
from app.adapter.todo.real_clock import RealClock
from app.adapter.todo.uuid_generator import UuidGenerator
from app.application.todo.create_todo import CreateTodo
from app.application.todo.delete_todo import DeleteTodo
from app.application.todo.get_todo import GetTodo
from app.application.todo.list_todos import ListTodos
from app.application.todo.toggle_todo import ToggleTodo
from app.http import common
from app.http.common import Caller
from app.http.schemas import (
    AccountView,
    AuthConfig,
    CodeInput,
    CredentialsInput,
    DeleteResult,
    EnrolmentView,
    EraseInput,
    EraseResult,
    Error,
    ErrorList,
    Health,
    LoginView,
    LogoutResult,
    RecoveryCodesView,
    TodoCreateInput,
    TodoList,
    TodoView,
    TokenView,
)

# Ni /docs ni /openapi.json en service : le contrat est un fichier versionné (openapi/), et les
# deux adaptateurs HTTP exposent ainsi exactement les mêmes routes.
app = FastAPI(title="Todo — API", version="2.0.0", docs_url=None, redoc_url=None, openapi_url=None)

for _exc, _handler in common.EXCEPTION_HANDLERS.items():
    app.add_exception_handler(_exc, _handler)
_OPEN_PATHS = frozenset({"/api/health", "/api/auth/register", "/api/auth/login", "/api/auth/config",
                         "/api/auth/oidc/start", "/api/auth/oidc/callback"})
_PASSWORD_PATHS = frozenset({"/api/auth/register", "/api/auth/login"})
# Routes du second facteur : leur identité est la session partielle (ADR-003).
_SECOND_FACTOR_PATHS = {
    "/api/auth/second-factor/verify": (common.VERIFY_KINDS, False),
    "/api/auth/second-factor/enrolment": (common.ENROLMENT_KINDS, True),
    "/api/auth/second-factor/enrolment/confirm": (common.ENROLMENT_KINDS, True),
}


def _on_invalid_request(request: Request, exc: Exception):
    """Corps refusé. FastAPI lit et valide le corps AVANT de résoudre l'identité : sur une route
    protégée, on résout donc l'identité ici, pour que l'appelant sans identité reçoive 401 quel
    que soit son corps — comme sous l'adaptateur Starlette. Le détail de Pydantic, qui recopie la
    valeur fautive (un mot de passe, par exemple), ne sort jamais."""
    if request.url.path in _PASSWORD_PATHS:
        try:
            common.refuse_password_routes()  # identité déléguée : 403, quel que soit le corps
        except common.PasswordRoutesClosed as refusal:
            return common.EXCEPTION_HANDLERS[common.PasswordRoutesClosed](request, refusal)
    if request.url.path not in _OPEN_PATHS:
        try:
            with factory.persistence() as p:
                if request.url.path in _SECOND_FACTOR_PATHS:
                    common.identify_second_factor(request, p, *_SECOND_FACTOR_PATHS[request.url.path])
                else:
                    common.identify(request, p)
        except (common.Unauthenticated, common.OriginRefused, common.SecondFactorDelegated) as refusal:
            return common.EXCEPTION_HANDLERS[type(refusal)](request, refusal)
    return common.EXCEPTION_HANDLERS[common.InvalidBody](request, exc)


app.add_exception_handler(RequestValidationError, _on_invalid_request)

# Schémas de sécurité du contrat. `auto_error=False` : ils DÉCRIVENT ; la décision est prise par
# common.identify, commun aux deux adaptateurs.
_bearer = HTTPBearer(auto_error=False, scheme_name="bearerAuth",
                     description="Jeton opaque délivré par POST /api/auth/token, depuis une session récente.")
_cookie = APIKeyCookie(name=common.SESSION_COOKIE, auto_error=False, scheme_name="sessionCookie",
                       description="Session du front, posée par POST /api/auth/login "
                                   "(HttpOnly, SameSite=Strict, Secure).")
_preauth = APIKeyCookie(name=common.PREAUTH_COOKIE, auto_error=False, scheme_name="preauthCookie",
                        description="Session partielle du second facteur, posée par POST /api/auth/login "
                                    "quand un code ou un enrôlement est attendu (dix minutes) ; "
                                    "n'ouvre que les routes du second facteur.")

_AUTH = {401: {"model": Error}, 403: {"model": Error}}
# Données protégées par personne (ADR-005) : service de clés injoignable ou accès révoqué.
_CLES = {503: {"model": Error}}
_BODY = {422: {"model": Error}}


def get_persistence() -> Iterator[Persistence]:
    # Choix d'adaptateur (CQRS ou ORM) transparent pour le routeur, via la fabrique.
    with factory.persistence() as p:
        yield p


# Dépendances déclarées une fois, en `Annotated` : aucun appel dans les valeurs par défaut.
Pers = Annotated[Persistence, Depends(get_persistence)]
Porteur = Annotated[object, Security(_bearer)]
Session = Annotated[object, Security(_cookie)]
Partielle = Annotated[object, Security(_preauth)]


def caller(request: Request, p: Pers,
           _b: Porteur, _c: Session) -> Caller:
    who = common.identify(request, p)
    common.require_json(request)  # après l'identité : sans elle, la réponse reste 401
    return who


def session_caller(request: Request, p: Pers,
                   _c: Session) -> Caller:
    """Routes réservées à la session du navigateur (émission d'un jeton porteur)."""
    who = common.identify(request, p)
    common.require_json(request)
    return who


def verify_caller(request: Request, p: Pers,
                  _p: Partielle) -> Caller:
    who = common.identify_second_factor(request, p, common.VERIFY_KINDS, session_allowed=False)
    common.require_json(request)
    return who


def enrolment_caller(request: Request, p: Pers,
                     _p: Partielle, _c: Session) -> Caller:
    who = common.identify_second_factor(request, p, common.ENROLMENT_KINDS, session_allowed=True)
    common.require_json(request)
    return who


def same_origin(request: Request) -> None:
    common.refuse_password_routes()
    common.refuse_foreign_origin(request)
    common.require_json(request)


# --- Santé ---

Identite = Annotated[Caller, Depends(caller)]
IdentiteDeSession = Annotated[Caller, Depends(session_caller)]
IdentiteAVerifier = Annotated[Caller, Depends(verify_caller)]
IdentiteAEnroler = Annotated[Caller, Depends(enrolment_caller)]


@app.get("/api/health", response_model=Health, operation_id="health",
         responses={503: {"model": Health}})
def health(response: Response) -> dict:
    try:
        factory.ping()
    except Exception:  # noqa: BLE001 — la sonde ne dit jamais pourquoi
        response.status_code = 503
        return common.health_view("indisponible")
    return common.health_view("ok")


# --- Identité ---

@app.post("/api/auth/register", response_model=AccountView, status_code=201, operation_id="register",
          responses={400: {"model": ErrorList}, 403: {"model": Error}, 409: {"model": Error}, **_BODY},
          dependencies=[Depends(same_origin)])
def register(body: CredentialsInput, p: Pers) -> dict:
    return common.register(p, body.email, body.password).to_view()


@app.post("/api/auth/login", response_model=LoginView, operation_id="login",
          responses={401: {"model": Error}, 403: {"model": Error}, 429: {"model": Error}, **_BODY},
          dependencies=[Depends(same_origin)])
def login(body: CredentialsInput, response: Response, p: Pers) -> dict:
    issued = common.log_in(p, body.email, body.password)
    common.set_session_cookie(response, issued)
    return common.login_view(issued, body.email)


@app.get("/api/auth/config", response_model=AuthConfig, operation_id="authConfig")
def auth_config() -> dict:
    return common.auth_config_view()


# --- Identité déléguée (ADR-006) : redirections, jamais de jeton dans le navigateur ---

_REDIRECTION = {"description": "Redirection (Location)"}


@app.get("/api/auth/oidc/start", response_class=RedirectResponse, status_code=303, operation_id="oidcStart",
         responses={303: _REDIRECTION, 404: {"model": Error}, 503: {"model": Error}})
def oidc_start() -> RedirectResponse:
    return RedirectResponse(common.oidc_start(), status_code=303)


@app.get("/api/auth/oidc/callback", response_class=RedirectResponse, status_code=303,
         operation_id="oidcCallback", responses={303: _REDIRECTION, 404: {"model": Error}})
def oidc_callback(p: Pers, code: Annotated[str, Query()] = "",
                  state: Annotated[str, Query()] = "") -> RedirectResponse:
    lieu, issued = common.oidc_callback(p, code, state)
    response = RedirectResponse(lieu, status_code=303)
    if issued is not None:
        common.set_session_cookie(response, issued)
    return response


# --- Second facteur (ADR-003) ---

@app.post("/api/auth/second-factor/verify", response_model=AccountView, operation_id="verifySecondFactor",
          responses={**_AUTH, 429: {"model": Error}, **_BODY})
def verify_second_factor(body: CodeInput, response: Response, who: IdentiteAVerifier,
                         p: Pers) -> dict:
    issued = common.verify_second_factor(p, who, body.code)
    common.set_session_cookie(response, issued)
    return common.account_view(p, who.identity)


@app.post("/api/auth/second-factor/enrolment", response_model=EnrolmentView,
          operation_id="startSecondFactorEnrolment", responses={**_AUTH, 409: {"model": Error}})
def start_enrolment(who: IdentiteAEnroler, p: Pers) -> dict:
    return common.start_enrolment(p, who)


@app.post("/api/auth/second-factor/enrolment/confirm", response_model=RecoveryCodesView,
          operation_id="confirmSecondFactorEnrolment",
          responses={**_AUTH, 409: {"model": Error}, 429: {"model": Error}, **_BODY})
def confirm_enrolment(body: CodeInput, response: Response, who: IdentiteAEnroler,
                      p: Pers) -> dict:
    view, issued = common.confirm_enrolment(p, who, body.code)
    common.set_session_cookie(response, issued)
    return view


@app.post("/api/auth/token", response_model=TokenView, operation_id="issueToken", responses=_AUTH)
def issue_token(who: IdentiteDeSession, p: Pers) -> dict:
    return common.token_view(common.issue_token(p, who))


@app.post("/api/auth/logout", response_model=LogoutResult, operation_id="logout", responses=_AUTH)
def logout(response: Response, who: Identite,
           p: Pers) -> dict:
    result = common.log_out(p, who)
    common.clear_session_cookie(response)
    return result


@app.get("/api/auth/me", response_model=AccountView, operation_id="me", responses=_AUTH)
def me(who: Identite, p: Pers) -> dict:
    return common.account_view(p, who.identity)


@app.delete("/api/auth/me", response_model=EraseResult, operation_id="eraseAccount",
            responses={400: {"model": ErrorList}, **_AUTH, **_BODY, **_CLES})
def erase_account(body: EraseInput, response: Response, who: IdentiteDeSession,
                  p: Pers) -> dict:
    result = common.erase_account(p, who, body.confirmation)
    common.clear_session_cookie(response)
    return result


# --- Todos (toutes protégées ; le propriétaire est l'identité de l'appelant) ---

@app.get("/api/todos", response_model=TodoList, operation_id="listTodos", responses={**_AUTH, **_CLES})
def list_todos(who: Identite, p: Pers) -> dict:
    return {"items": ListTodos(p.todos).execute(who.identity)}


@app.post("/api/todos", response_model=TodoView, status_code=201, operation_id="createTodo",
          responses={400: {"model": ErrorList}, **_AUTH, **_BODY, **_CLES})
def create_todo(body: TodoCreateInput, who: Identite,
                p: Pers) -> dict:
    todo = CreateTodo(p.todos, RealClock(), UuidGenerator()).execute(who.identity, body.model_dump())
    return todo.to_view()


@app.get("/api/todos/{id}", response_model=TodoView, operation_id="getTodo",
         responses={404: {"model": Error}, **_AUTH, **_CLES})
def get_todo(id: str, who: Identite, p: Pers) -> dict:
    return GetTodo(p.todos).execute(who.identity, id).to_view()


@app.patch("/api/todos/{id}", response_model=TodoView, operation_id="toggleTodo",
           responses={404: {"model": Error}, **_AUTH, **_CLES})
def toggle_todo(id: str, who: Identite, p: Pers) -> dict:
    return ToggleTodo(p.todos, RealClock()).execute(who.identity, id).to_view()


@app.delete("/api/todos/{id}", response_model=DeleteResult, operation_id="deleteTodo",
            responses={404: {"model": Error}, **_AUTH, **_CLES})
def delete_todo(id: str, who: Identite, p: Pers) -> dict:
    return DeleteTodo(p.todos).execute(who.identity, id)


# Front statique (îlot Svelte + client généré). Monté en dernier : les routes /api priment.
# Seul `public/` est servi : ni sources, ni migrations, ni configuration.
_public = Path(__file__).resolve().parents[2] / "public"
if _public.is_dir() and os.environ.get("TODO_SERVE_STATIC", "1") == "1":
    app.mount("/", StaticFiles(directory=str(_public), html=True), name="public")
