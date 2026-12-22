"""Schémas Pydantic — désérialisation stricte (extra='forbid' = deny_unknown_fields, gate contrat).
Aucun schéma d'entrée ne porte de propriétaire : il vient de l'identité, jamais de la requête."""
from __future__ import annotations

from pydantic import BaseModel, ConfigDict


class TodoCreateInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str


class TodoView(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: str
    title: str
    done: bool
    createdAt: str
    updatedAt: str


class TodoList(BaseModel):
    items: list[TodoView]


class DeleteResult(BaseModel):
    deleted: bool


class ErrorList(BaseModel):
    errors: list[str]


class Error(BaseModel):
    error: str


class CredentialsInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    email: str
    password: str


class AccountView(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: str
    email: str


class LoginView(BaseModel):
    """`step` : `complete` (session ouverte), `mfa` (code du second facteur attendu) ou
    `enrolement` (second facteur à enrôler) — ADR-003."""
    model_config = ConfigDict(extra="forbid")
    id: str
    email: str
    step: str


class CodeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: str


class EnrolmentView(BaseModel):
    model_config = ConfigDict(extra="forbid")
    secret: str
    otpauthUri: str


class RecoveryCodesView(BaseModel):
    model_config = ConfigDict(extra="forbid")
    recoveryCodes: list[str]


class TokenView(BaseModel):
    model_config = ConfigDict(extra="forbid")
    token: str
    tokenType: str
    expiresAt: str


class LogoutResult(BaseModel):
    """`endSessionUrl` : identité déléguée (ADR-006), adresse de fin de session chez le
    fournisseur, où le front envoie le navigateur ; None en mode interne."""
    loggedOut: bool
    endSessionUrl: str | None = None


class AuthConfig(BaseModel):
    """Mode d'identité de l'instance (ADR-006) : `interne` ou `oidc` ; inscription ouverte ?"""
    mode: str
    registration: bool


class EraseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    confirmation: str


class EraseResult(BaseModel):
    erased: bool


class Health(BaseModel):
    status: str
    secondFactor: str
