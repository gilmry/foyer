"""Second facteur (ADR-003, contrat commun des kits foyer#46) — règles pures, sans I/O.

- TOTP (RFC 6238 sur HOTP, RFC 4226) : HMAC-SHA-1, 6 chiffres, pas de 30 s depuis l'époque Unix ;
  un pas de tolérance de part et d'autre ; chaque pas de la fenêtre est comparé en temps constant,
  sans court-circuit ;
- rejeu : un pas inférieur ou égal au dernier pas accepté pour le compte est refusé ;
- codes de récupération : dix, douze signes d'un alphabet sans confusion (environ 59 bits), saisis
  sans souci de casse, d'espaces ni de tirets ; à usage unique ;
- lien `otpauth://` : émetteur, compte (encodé une fois), secret en base 32 sans remplissage ;
- exigence : le réglage de l'instance (`exige`, `facultatif`, `suspendu`) et ce que le projet
  décide pour un compte (un rôle, par exemple) disent quelle étape suit le mot de passe.

Le secret n'est jamais conservé en clair : l'adaptateur `AesGcmSecretBox` le chiffre."""
from __future__ import annotations

import base64
import hashlib
import hmac
import struct
from dataclasses import dataclass
from datetime import datetime, timedelta
from urllib.parse import quote

PAS = 30
CHIFFRES = 6
TOLERANCE = 1
SECRET_OCTETS = 20  # RFC 4226 §4 : 160 bits recommandés
ENROLEMENT_TTL = timedelta(minutes=10)
SESSION_PARTIELLE = timedelta(minutes=10)

NB_CODES = 10
ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"  # sans 0, 1, i, l, o (31 signes)
LONGUEUR_CODE = 12  # 12 × log2(31) ≈ 59 bits

EMETTEUR = "Todo"
_SEPARATEURS = str.maketrans("", "", " -")

# Réglage de l'instance (TODO_SECOND_FACTEUR).
EXIGE = "exige"            # tout compte enrôle un facteur et le présente (défaut, foyer#46)
FACULTATIF = "facultatif"  # le facteur enrôlé est exigé ; l'enrôlement est exigé si le projet le décide
SUSPENDU = "suspendu"      # l'opérateur a suspendu l'exigence : le mot de passe suffit
REGLAGES = (EXIGE, FACULTATIF, SUSPENDU)

# Étapes qui suivent un mot de passe juste (états de session du contrat commun).
ETAPE_CODE = "mfa"              # un facteur est enrôlé : son code est attendu
ETAPE_ENROLEMENT = "enrolement"  # aucun facteur, mais il est exigé : l'enrôler d'abord
ETAPE_COMPLETE = "complete"


class SecretIllisible(Exception):
    """Le chiffré ne se déchiffre pas (autre compte, autre clé, octet changé)."""


@dataclass(frozen=True)
class SecondFactor:
    account_id: str
    secret_chiffre: bytes
    cle_id: str
    dernier_pas: int | None
    actif: bool
    cree_le: datetime


def etape_apres_mot_de_passe(reglage: str, facteur_actif: bool, exige_pour_le_compte: bool) -> str:
    """L'étape qui suit un mot de passe juste. Un réglage inconnu vaut `exige` (échec fermé)."""
    if reglage == SUSPENDU:
        return ETAPE_COMPLETE
    if facteur_actif:
        return ETAPE_CODE
    if reglage != FACULTATIF or exige_pour_le_compte:
        return ETAPE_ENROLEMENT
    return ETAPE_COMPLETE


def pas_de(instant: datetime) -> int:
    if instant.utcoffset() is None:
        raise ValueError("Un instant sans fuseau ne se ramène pas à un pas TOTP.")
    return int(instant.timestamp()) // PAS


def code_totp(secret: bytes, pas: int, chiffres: int = CHIFFRES) -> str:
    compteur = (pas % (1 << 64)).to_bytes(8, "big")  # compteur HOTP sur 64 bits (RFC 4226 §5.1)
    empreinte = hmac.new(secret, compteur, hashlib.sha1).digest()
    decalage = empreinte[-1] & 0x0F
    valeur = struct.unpack(">I", empreinte[decalage:decalage + 4])[0] & 0x7FFFFFFF
    return str(valeur % (10 ** chiffres)).zfill(chiffres)


def est_code_totp(code: object) -> bool:
    return isinstance(code, str) and len(code) == CHIFFRES and code.isascii() and code.isdigit()


def pas_accepte(secret: bytes, code: str, instant: datetime, dernier_pas: int | None) -> int | None:
    """Le pas du code s'il est dans la fenêtre et postérieur au dernier accepté, sinon None. Chaque
    pas de la fenêtre est comparé (temps constant, aucun court-circuit)."""
    if not est_code_totp(code):
        return None
    courant = pas_de(instant)
    retenu = None
    for pas in range(courant - TOLERANCE, courant + TOLERANCE + 1):
        egal = hmac.compare_digest(code_totp(secret, pas).encode("ascii"), code.encode("ascii"))
        if egal and retenu is None and (dernier_pas is None or pas > dernier_pas):
            retenu = pas
    return retenu


def normaliser_code(saisie: object) -> str | None:
    """La forme canonique (12 signes de l'alphabet, minuscules) d'un code de récupération saisi."""
    if not isinstance(saisie, str) or len(saisie) > 4 * LONGUEUR_CODE:
        return None
    brut = saisie.strip().translate(_SEPARATEURS).lower()
    if len(brut) != LONGUEUR_CODE or any(c not in ALPHABET for c in brut):
        return None
    return brut


def code_affiche(code: str) -> str:
    """xxxx-xxxx-xxxx : la forme remise à l'utilisateur."""
    return "-".join(code[i:i + 4] for i in range(0, LONGUEUR_CODE, 4))


def secret_affiche(secret: bytes) -> str:
    return base64.b32encode(secret).decode("ascii").rstrip("=")


def secret_lu(texte: str) -> bytes:
    """L'inverse de `secret_affiche` : le secret saisi dans une application d'authentification."""
    return base64.b32decode(texte + "=" * (-len(texte) % 8))


def lien_otpauth(secret: bytes, courriel: str) -> str:
    """`otpauth://totp/Todo:<courriel>?…` ; le libellé est encodé une seule fois : aucun signe
    réservé ne passe (`&`, `?`, `#`, `%`), il ne peut injecter aucun paramètre."""
    libelle = quote(f"{EMETTEUR}:{courriel}", safe=":@")
    return (f"otpauth://totp/{libelle}?secret={secret_affiche(secret)}&issuer={EMETTEUR}"
            f"&algorithm=SHA1&digits={CHIFFRES}&period={PAS}")
