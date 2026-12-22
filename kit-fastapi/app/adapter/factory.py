"""Sélection de l'adaptateur de persistance — CQRS (SQL pur) ou ORM (SQLAlchemy).

Piloté par TODO_PERSISTENCE :
  - `cqrs` (défaut) : psycopg, séparation commandes/requêtes.
  - `orm`          : SQLAlchemy.
Le schéma est posé par les mêmes migrations SQL dans les deux cas (`python -m app.migrate up`).

Les DEUX implémentent les mêmes ports (todos, comptes, jetons, essais de connexion, second
facteur et codes de récupération) →
interchangeables sans toucher au domaine ni à l'application. Ce choix est un point d'ADR
(cf. bmad/archetypes.md), pas une question au PO non-développeur : défaut annoncé `cqrs`
(cf. pilote/defaults.md). Une connexion par requête, fermée en sortie."""
from __future__ import annotations

import os
from collections.abc import Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from functools import lru_cache

from app.domain.identity.ports import (
    AccountRepository,
    LoginAttempts,
    RecoveryCodeRepository,
    SecondFactorRepository,
    TokenRepository,
)
from app.domain.protection.chiffrement import Chiffreur
from app.domain.protection.comptes_proteges import ComptesProteges
from app.domain.protection.protection import Protecteur, Protection, SansCoffre
from app.domain.protection.todos_proteges import TodosProteges
from app.domain.todo.repository import TodoRepository


@dataclass(frozen=True)
class Persistence:
    todos: TodoRepository
    accounts: AccountRepository
    tokens: TokenRepository
    attempts: LoginAttempts
    factors: SecondFactorRepository
    recovery: RecoveryCodeRepository
    protecteur: Protecteur | None = None


@lru_cache(maxsize=1)
def chiffreur() -> Chiffreur:
    """Le chiffreur du processus (ADR-005) : un seul, pour que le cache court serve d'une requête à
    l'autre. Choisi par CHIFFREMENT ; une configuration invalide refuse de démarrer."""
    from app import config
    from app.adapter.protection.chiffreurs import Local, OpenBao, SansEffet
    variante = config.chiffrement()
    if variante == "clair":
        return SansEffet()
    if variante == "local":
        return Local(config.cle_locale())
    bao = config.openbao()
    return OpenBao(bao["adresse"], bao["cle"], jeton=bao["jeton"], role_id=bao["role_id"],
                   secret_id=bao["secret_id"], cache_ttl=config.cache_ttl() if variante == "openbao-cache" else None,
                   cle_index=bao["cle_index"])


@contextmanager
def protection() -> Iterator[Protecteur]:
    """Le protecteur d'une requête : niveau, chiffreur du processus, coffre de clés (une connexion
    à la base des clés, fermée en sortie ; aucune sous les anciens standards)."""
    from app import config
    from app.adapter.todo.real_clock import RealClock
    from app.adapter.todo.uuid_generator import UuidGenerator
    niveau = Protection(config.protection())
    if niveau is Protection.CLAIR:
        yield Protecteur(niveau, chiffreur(), SansCoffre(), UuidGenerator(), RealClock())
        return
    from app.adapter.protection.coffre_postgres import CoffrePostgres
    coffre = CoffrePostgres.ouvrir(config.cles_dsn())
    try:
        yield Protecteur(niveau, chiffreur(), coffre, UuidGenerator(), RealClock())
    finally:
        coffre.fermer()


def kind() -> str:
    return "orm" if os.environ.get("TODO_PERSISTENCE", "cqrs").lower() == "orm" else "cqrs"


@contextmanager
def persistence(which: str | None = None) -> Iterator[Persistence]:
    with _persistence(which) as p, protection() as protecteur:
        # Le titre des todos et le courriel des comptes passent par le protecteur (ADR-005) :
        # chiffrés sous la clé de leur personne aux nouveaux standards (le courriel retrouvé par
        # son index aveugle), tels quels aux anciens.
        yield Persistence(TodosProteges(p[0], protecteur), ComptesProteges(p[1], protecteur), *p[2:], protecteur)


@contextmanager
def _persistence(which: str | None = None) -> Iterator[tuple]:
    if (which or kind()) == "orm":
        from sqlalchemy.orm import Session

        from app.adapter.identity.orm_identity_store import (
            OrmAccountRepository,
            OrmLoginAttempts,
            OrmTokenRepository,
        )
        from app.adapter.identity.orm_second_factor_store import (
            OrmRecoveryCodeRepository,
            OrmSecondFactorRepository,
        )
        from app.adapter.orm_models import engine
        from app.adapter.todo.orm_todo_repository import OrmTodoRepository
        with Session(engine(), expire_on_commit=False) as session:
            yield (OrmTodoRepository(session), OrmAccountRepository(session),
                              OrmTokenRepository(session), OrmLoginAttempts(session),
                              OrmSecondFactorRepository(session), OrmRecoveryCodeRepository(session))
    else:  # cqrs (SQL pur)
        from app.adapter.identity.cqrs_identity_store import (
            CqrsAccountRepository,
            CqrsLoginAttempts,
            CqrsTokenRepository,
        )
        from app.adapter.identity.cqrs_second_factor_store import (
            CqrsRecoveryCodeRepository,
            CqrsSecondFactorRepository,
        )
        from app.adapter.todo.cqrs_todo_repository import CqrsTodoRepository
        from app.db import connect
        conn = connect()
        try:
            yield (CqrsTodoRepository(conn), CqrsAccountRepository(conn),
                              CqrsTokenRepository(conn), CqrsLoginAttempts(conn),
                              CqrsSecondFactorRepository(conn), CqrsRecoveryCodeRepository(conn))
        finally:
            conn.close()


def ping() -> None:
    """Sonde de santé : la base répond-elle ? Lève l'exception du pilote sinon."""
    from app.db import connect
    conn = connect()
    try:
        conn.execute("SELECT 1")
    finally:
        conn.close()


def second_factor_box(keys: tuple[bytes, ...]):
    """Le chiffrement des secrets du second facteur (ADR-003) : AES-256-GCM sous les clés données,
    la courante d'abord ; None sans clé (réglage `suspendu`)."""
    from app.adapter.identity.aes_gcm_secret_box import AesGcmSecretBox
    return AesGcmSecretBox(*keys) if keys else None


def second_factor_secrets():
    """L'aléa du second facteur : secrets TOTP et codes de récupération."""
    from app.adapter.identity.alea_du_second_facteur import AleaDuSecondFacteur
    return AleaDuSecondFacteur()


# --- Identité déléguée (ADR-006) : le client OpenID Connect et sa table de demandes ---

class OidcRefused(Exception):
    """Retour du fournisseur refusé (demande inconnue, rejouée, échue ; jeton ou identité rejetés)."""


class OidcUnreachable(Exception):
    """Fournisseur d'identité injoignable ou réponse illisible."""


@lru_cache(maxsize=1)
def oidc_client():
    """Le client du processus (découverte et clés publiques en mémoire), lu de la configuration."""
    from app import config
    from app.adapter.identity.oidc import OidcClient, OidcConfig
    c = config.oidc()
    return OidcClient(OidcConfig(c["issuer"], c["client_id"], c["client_secret"], c["redirect_uri"], c["interne"]))


@contextmanager
def _oidc_erreurs() -> Iterator[None]:
    from app.adapter.identity.oidc import (
        OidcRejectedError,
        OidcRequestError,
        OidcUnavailableError,
    )
    try:
        yield
    except (OidcRequestError, OidcRejectedError) as exc:
        raise OidcRefused(str(exc)) from None
    except OidcUnavailableError as exc:
        raise OidcUnreachable(str(exc)) from None


def oidc_start(now) -> str:
    """Range une demande (état en empreinte, vérificateur, nonce) ; rend l'adresse du fournisseur."""
    from app.db import connect
    with _oidc_erreurs():
        conn = connect()
        try:
            return oidc_client().start(conn, now)
        finally:
            conn.close()


def oidc_finish(code: str, state: str, now):
    """Consomme la demande, échange le code, vérifie le jeton : rend l'`ExternalIdentity`."""
    from app.db import connect
    with _oidc_erreurs():
        conn = connect()
        try:
            return oidc_client().finish(conn, code, state, now)
        finally:
            conn.close()


def oidc_end_session_url() -> str | None:
    return oidc_client().end_session_url()
