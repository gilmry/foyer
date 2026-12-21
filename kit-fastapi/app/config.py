"""Configuration — tout vient de l'environnement. Aucun secret en dur (gate G1).

Base : DATABASE_URL, ou DB_HOST, DB_PORT, DB_NAME, DB_USER, DB_PASSWORD.
Identité (ADR-001) :
  TODO_ENV            production (défaut) | development. En développement seulement : cookie sans
                      l'attribut Secure, clé d'instance facultative.
  TODO_SECRET_KEY     clé de l'instance (empreintes des jetons). Exigée hors développement,
                      32 caractères au moins ; tirée sur le serveur par deployer.sh.
  TODO_REGISTRATION   closed (défaut) | open : la route d'inscription est-elle ouverte ?
  TODO_PUBLIC_URL     adresse publique (https://…) : origine attendue des requêtes à cookie.
                      Exigée hors développement.
  TODO_SESSION_TTL, TODO_BEARER_TTL  durées de vie en secondes (défauts : 12 h, 30 jours).
Second facteur (ADR-003) :
  TODO_SECOND_FACTEUR exige (défaut) | facultatif | suspendu. Toute autre valeur : refus de démarrer.
  TODO_MFA_KEY        clé d'instance du chiffrement des secrets TOTP, 64 caractères hexadécimaux
                      (32 octets) ; exigée sauf sous `suspendu` ; tirée sur le serveur par
                      deployer.sh. `TODO_MFA_KEY_ANCIENNES` : anciennes clés, séparées par des
                      virgules, encore lues (rotation).
Identité déléguée (ADR-006) :
  TODO_IDENTITE       interne (défaut) | oidc. Sous oidc : connexion par le fournisseur OpenID
                      Connect seulement (mot de passe et inscription fermés), second facteur
                      délégué au fournisseur, TODO_MFA_KEY non exigée.
  OIDC_ISSUER, OIDC_CLIENT_ID, OIDC_CLIENT_SECRET, OIDC_REDIRECT_URI  exigées sous oidc ;
  OIDC_URL_INTERNE    base par laquelle le serveur joint le fournisseur, si elle diffère de
                      celle du navigateur (réseau de conteneurs)."""
from __future__ import annotations

import os
from datetime import timedelta


class ConfigError(RuntimeError):
    """Réglage manquant ou invalide : l'application refuse de démarrer plutôt que de s'affaiblir."""


def dsn() -> str:
    return os.environ.get(
        "DATABASE_URL",
        "host={h} port={p} dbname={d} user={u} password={pw}".format(
            h=os.environ.get("DB_HOST", "localhost"),
            p=os.environ.get("DB_PORT", "5432"),
            d=os.environ.get("DB_NAME", "todo"),
            u=os.environ.get("DB_USER", "todo"),
            pw=os.environ.get("DB_PASSWORD", ""),
        ),
    )


def is_development() -> bool:
    return os.environ.get("TODO_ENV", "production").lower() == "development"


def secret_key() -> str:
    key = os.environ.get("TODO_SECRET_KEY", "")
    if len(key) >= 32:
        return key
    if is_development():
        return key
    raise ConfigError("TODO_SECRET_KEY est absente ou trop courte (32 caractères au moins).")


IDENTITES = ("interne", "oidc")


def identity_mode() -> str:
    value = os.environ.get("TODO_IDENTITE", "interne").strip().lower() or "interne"
    if value not in IDENTITES:
        raise ConfigError("TODO_IDENTITE doit valoir interne ou oidc.")
    return value


def delegated() -> bool:
    return identity_mode() == "oidc"


def oidc() -> dict[str, str]:
    """Réglages du fournisseur OpenID Connect (ADR-006), exigés sous TODO_IDENTITE=oidc."""
    def requise(nom: str) -> str:
        value = os.environ.get(nom, "").strip()
        if not value:
            raise ConfigError(f"{nom} est absente : elle est exigée par TODO_IDENTITE=oidc.")
        return value
    issuer = requise("OIDC_ISSUER").rstrip("/")
    redirect = requise("OIDC_REDIRECT_URI")
    for nom, url in (("OIDC_ISSUER", issuer), ("OIDC_REDIRECT_URI", redirect)):
        if not url.startswith("https://") and not (is_development() and url.startswith("http://")):
            raise ConfigError(f"{nom} doit être en https:// (http:// admis en développement seulement).")
    return {"issuer": issuer, "client_id": requise("OIDC_CLIENT_ID"),
            "client_secret": requise("OIDC_CLIENT_SECRET"), "redirect_uri": redirect,
            "interne": os.environ.get("OIDC_URL_INTERNE", "").strip().rstrip("/")}


def registration_open() -> bool:
    """Jamais sous l'identité déléguée : les comptes naissent chez le fournisseur."""
    return os.environ.get("TODO_REGISTRATION", "closed").lower() == "open" and not delegated()


def public_origin() -> str | None:
    """Origine attendue des requêtes à cookie (schéma compris). Exigée hors développement : sans
    elle, le contrôle se replierait sur l'hôte de la requête, sans pouvoir comparer le schéma."""
    url = os.environ.get("TODO_PUBLIC_URL", "").strip().rstrip("/").lower()
    if url:
        if not url.startswith(("https://", "http://")) or "/" in url.split("://", 1)[1]:
            raise ConfigError("TODO_PUBLIC_URL doit être de la forme https://hôte[:port], sans chemin.")
        return url
    if is_development():
        return None
    raise ConfigError("TODO_PUBLIC_URL est absente : elle est exigée hors développement.")


def cookie_secure() -> bool:
    return not is_development()


def _seconds(name: str, default: int) -> timedelta:
    try:
        value = int(os.environ.get(name, default))
    except ValueError as exc:
        raise ConfigError(f"{name} doit être un nombre de secondes.") from exc
    if value <= 0:
        raise ConfigError(f"{name} doit être positif.")
    return timedelta(seconds=value)


def session_ttl() -> timedelta:
    return _seconds("TODO_SESSION_TTL", 12 * 3600)


def bearer_ttl() -> timedelta:
    return _seconds("TODO_BEARER_TTL", 30 * 24 * 3600)


def second_factor_setting() -> str:
    from app.domain.identity.second_factor import EXIGE, REGLAGES
    value = os.environ.get("TODO_SECOND_FACTEUR", EXIGE).strip().lower() or EXIGE
    if value not in REGLAGES:
        raise ConfigError("TODO_SECOND_FACTEUR doit valoir exige, facultatif ou suspendu.")
    return value


def _hex_key(name: str, value: str) -> bytes:
    value = value.strip()
    if len(value) != 64:
        raise ConfigError(f"{name} doit compter 64 caractères hexadécimaux (32 octets).")
    try:
        return bytes.fromhex(value)
    except ValueError as exc:
        raise ConfigError(f"{name} doit compter 64 caractères hexadécimaux (32 octets).") from exc


def mfa_keys() -> tuple[bytes, ...]:
    """Clés du second facteur, la courante d'abord ; vide sans clé sous `suspendu` ou `oidc`."""
    from app.domain.identity.second_factor import SUSPENDU
    current = os.environ.get("TODO_MFA_KEY", "")
    if not current.strip():
        # Suspendu, ou délégué au fournisseur d'identité (ADR-006) : aucune clé exigée.
        if second_factor_setting() == SUSPENDU or delegated():
            return ()
        raise ConfigError("TODO_MFA_KEY est absente : elle est exigée sauf sous TODO_SECOND_FACTEUR=suspendu ou TODO_IDENTITE=oidc.")
    keys = [_hex_key("TODO_MFA_KEY", current)]
    for old in os.environ.get("TODO_MFA_KEY_ANCIENNES", "").split(","):
        if old.strip():
            keys.append(_hex_key("TODO_MFA_KEY_ANCIENNES", old))
    return tuple(keys)


# --- Protection des données par personne (ADR-005) ---
#   TODO_PROTECTION        clair (défaut, anciens standards) | par-personne (nouveaux standards)
#   CHIFFREMENT            clair | local | openbao | openbao-cache (défaut : clair, ou openbao-cache
#                          sous par-personne) ; local (clé maîtresse dans le processus,
#                          CHIFFREMENT_CLE_LOCALE) est refusé avec par-personne hors développement
#   CHIFFREMENT_CACHE_TTL_S  durée du cache court des clés (openbao-cache), défaut 30, plafond 300
#   OPENBAO_ADDR, OPENBAO_CLE  adresse d'OpenBao et nom de la clé transit (défaut kit-fastapi)
#   OPENBAO_CLE_INDEX      clé hmac de l'index aveugle du courriel (défaut <OPENBAO_CLE>-index)
#   OPENBAO_ROLE_ID + OPENBAO_SECRET_ID  accès AppRole de l'application ; OPENBAO_JETON : jeton
#                          fixe, mode dev d'OpenBao seulement, refusé avec l'AppRole
#   CLES_DATABASE_URL      le coffre de clés : une base SÉPARÉE de la base métier
PROTECTIONS = ("clair", "par-personne")
CHIFFREMENTS = ("clair", "local", "openbao", "openbao-cache")
CACHE_TTL_PLAFOND = 300


def protection() -> str:
    value = os.environ.get("TODO_PROTECTION", "clair").strip().lower() or "clair"
    if value not in PROTECTIONS:
        raise ConfigError("TODO_PROTECTION doit valoir clair ou par-personne.")
    return value


def chiffrement() -> str:
    defaut = "openbao-cache" if protection() == "par-personne" else "clair"
    value = os.environ.get("CHIFFREMENT", defaut).strip().lower() or defaut
    if value not in CHIFFREMENTS:
        raise ConfigError("CHIFFREMENT doit valoir clair, local, openbao ou openbao-cache.")
    if protection() == "par-personne":
        if value == "clair":
            raise ConfigError("TODO_PROTECTION=par-personne exige un chiffrement (local, openbao ou openbao-cache).")
        if value == "local" and not is_development():
            raise ConfigError("CHIFFREMENT=local garde la clé maîtresse dans le processus : refusé hors développement.")
    return value


def cle_locale() -> bytes:
    return _hex_key("CHIFFREMENT_CLE_LOCALE", os.environ.get("CHIFFREMENT_CLE_LOCALE", ""))


def cache_ttl() -> int:
    try:
        value = int(os.environ.get("CHIFFREMENT_CACHE_TTL_S", "30"))
    except ValueError as exc:
        raise ConfigError("CHIFFREMENT_CACHE_TTL_S doit être un nombre de secondes.") from exc
    if not 0 < value <= CACHE_TTL_PLAFOND:
        raise ConfigError(f"CHIFFREMENT_CACHE_TTL_S doit être compris entre 1 et {CACHE_TTL_PLAFOND}.")
    return value


def openbao() -> dict[str, str]:
    """Adresse, clé transit et accès d'OpenBao. AppRole, ou jeton fixe (mode dev) : jamais les deux."""
    adresse = os.environ.get("OPENBAO_ADDR", "").strip().rstrip("/")
    if not adresse.startswith(("http://", "https://")):
        raise ConfigError("OPENBAO_ADDR est absente ou invalide (http(s)://hôte:port).")
    role, secret = os.environ.get("OPENBAO_ROLE_ID", ""), os.environ.get("OPENBAO_SECRET_ID", "")
    jeton = os.environ.get("OPENBAO_JETON", "")
    if jeton and (role or secret):
        raise ConfigError("OPENBAO_JETON (mode dev) est refusé avec l'accès AppRole.")
    if not jeton and not (role and secret):
        raise ConfigError("OpenBao : OPENBAO_ROLE_ID et OPENBAO_SECRET_ID, ou OPENBAO_JETON en mode dev.")
    cle = os.environ.get("OPENBAO_CLE", "kit-fastapi").strip() or "kit-fastapi"
    return {"adresse": adresse, "cle": cle,
            "cle_index": os.environ.get("OPENBAO_CLE_INDEX", "").strip() or f"{cle}-index",
            "role_id": role, "secret_id": secret, "jeton": jeton}


def cles_dsn() -> str:
    value = os.environ.get("CLES_DATABASE_URL", "").strip()
    if not value:
        raise ConfigError("CLES_DATABASE_URL est absente : TODO_PROTECTION=par-personne exige un coffre de clés.")
    return value
