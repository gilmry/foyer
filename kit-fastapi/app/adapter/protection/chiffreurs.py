"""Adaptateurs du port `Chiffreur` (ADR-005) : clair, local (AES-256-GCM), OpenBao (transit).

- `SansEffet` (`clair`) : aucune clé ; sert les anciens standards.
- `Local` (`local`) : la clé maîtresse est dans le processus (`CHIFFREMENT_CLE_LOCALE`) ; une clé
  de personne est enveloppée par AES-256-GCM (nonce ‖ clé ‖ étiquette = 60 octets). Développement
  seulement : un backend volé livrerait la clé maîtresse.
- `OpenBao` (`openbao`, `openbao-cache`) : la clé maîtresse ne quitte jamais le moteur `transit` ;
  `datakey` engendre une clé de personne, `decrypt` la désenveloppe, `rewrap` la réenveloppe sous
  la version courante. Cache court facultatif (`cache_ttl`, plafond 300 s, 10 000 clés au plus),
  **vidé** dès qu'OpenBao répond 401, 403 ou 503 (accès révoqué, coffre scellé) ; une clé est
  oubliée avant sa destruction.

L'index aveugle (`indexer`) est un HMAC-SHA-256 sous une clé d'index distincte de la clé maîtresse :
`<OPENBAO_CLE>-index` dans le transit (type hmac, importée sans rotation), dérivée de la clé
maîtresse locale pour `local`, absente pour `clair`.

Un champ est chiffré localement par AES-256-GCM sous la clé de sa personne, avec son contexte
(`todo:<id>:title`) en donnée associée : nonce de 96 bits ‖ corps ‖ étiquette de 128 bits."""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import threading
import time
import urllib.error
import urllib.request

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from app.domain.protection.chiffrement import (
    CleDonnees,
    CleEnveloppee,
    Indisponible,
    Integrite,
    entree_index,
)

TAILLE_CLE = 32
TAILLE_NONCE = 12
_DELAI_S = 5
_CACHE_MAX = 10_000


def _chiffrer(cle: bytes, clair: bytes, donnee: bytes) -> bytes:
    nonce = os.urandom(TAILLE_NONCE)
    return nonce + AESGCM(cle).encrypt(nonce, clair, donnee)


def _dechiffrer(cle: bytes, chiffre: bytes, donnee: bytes) -> bytes:
    if len(chiffre) < TAILLE_NONCE + 16:
        raise Integrite("chiffré tronqué")
    try:
        return AESGCM(cle).decrypt(chiffre[:TAILLE_NONCE], chiffre[TAILLE_NONCE:], donnee)
    except InvalidTag:
        raise Integrite("chiffré altéré, ou d'une autre clé, ou d'un autre emplacement") from None


class _Refus(Indisponible):
    """OpenBao refuse le jeton (401, 403) : expiré, ou accès révoqué."""


class _ChampsAesGcm:
    """Chiffrement d'un champ sous une clé de personne : commun aux variantes à clé."""

    def chiffrer_champ(self, cle: CleDonnees, contexte: str, clair: str) -> bytes:
        return _chiffrer(cle.octets(), clair.encode("utf-8"), contexte.encode("utf-8"))

    def dechiffrer_champ(self, cle: CleDonnees, contexte: str, chiffre: bytes) -> str:
        return _dechiffrer(cle.octets(), bytes(chiffre), contexte.encode("utf-8")).decode("utf-8")

    def oublier(self, cle: CleEnveloppee) -> None:
        return None

    def reenvelopper(self, cle: CleEnveloppee) -> CleEnveloppee | None:
        return None


class SansEffet:
    """Anciens standards : aucune clé n'est jamais engendrée ni ouverte."""

    variante = "clair"

    def nouvelle_cle(self) -> tuple[CleDonnees, CleEnveloppee]:
        raise Indisponible("protection claire : aucune clé de personne")

    def desenvelopper(self, cle: CleEnveloppee) -> CleDonnees:
        raise Indisponible("protection claire : aucune clé de personne")

    def chiffrer_champ(self, cle: CleDonnees, contexte: str, clair: str) -> bytes:
        raise Indisponible("protection claire")

    def dechiffrer_champ(self, cle: CleDonnees, contexte: str, chiffre: bytes) -> str:
        raise Indisponible("protection claire")

    def oublier(self, cle: CleEnveloppee) -> None:
        return None

    def reenvelopper(self, cle: CleEnveloppee) -> CleEnveloppee | None:
        return None

    def indexer(self, contexte: str, valeur: str) -> str | None:
        return None


class Local(_ChampsAesGcm):
    variante = "local"
    _DONNEE = b"todo-cle-de-personne"

    def __init__(self, cle_maitresse: bytes) -> None:
        if len(cle_maitresse) != TAILLE_CLE:
            raise ValueError("La clé maîtresse locale fait 32 octets.")
        self._maitresse = bytes(cle_maitresse)
        # Clé d'index dérivée, distincte de la clé maîtresse (aucun HMAC sous la clé d'enveloppe).
        self._index = hmac.new(self._maitresse, b"todo-cle-d-index", hashlib.sha256).digest()

    def indexer(self, contexte: str, valeur: str) -> str | None:
        empreinte = hmac.new(self._index, entree_index(contexte, valeur), hashlib.sha256).digest()
        return "vault:v1:" + base64.b64encode(empreinte).decode("ascii")

    def nouvelle_cle(self) -> tuple[CleDonnees, CleEnveloppee]:
        octets = os.urandom(TAILLE_CLE)
        return CleDonnees(octets), CleEnveloppee(_chiffrer(self._maitresse, octets, self._DONNEE))

    def desenvelopper(self, cle: CleEnveloppee) -> CleDonnees:
        return CleDonnees(_dechiffrer(self._maitresse, bytes(cle), self._DONNEE))


class OpenBao(_ChampsAesGcm):
    """Moteur `transit` d'OpenBao, par son API HTTP (bibliothèque standard, délai de 5 s)."""

    def __init__(self, adresse: str, cle: str, jeton: str = "", role_id: str = "", secret_id: str = "",
                 cache_ttl: int | None = None, cle_index: str | None = None) -> None:
        self._adresse = adresse.rstrip("/")
        self._cle = cle
        self._cle_index = cle_index or f"{cle}-index"
        self._jeton_fixe = jeton
        self._role_id, self._secret_id = role_id, secret_id
        self._jeton = jeton
        self._expire_jeton = float("inf") if jeton else 0.0
        self._ttl = cache_ttl
        self._cache: dict[bytes, tuple[CleDonnees, float]] = {}
        self._verrou = threading.Lock()
        self.desenveloppements = 0  # appels à transit/decrypt, pour les mesures

    @property
    def variante(self) -> str:
        return "openbao-cache" if self._ttl else "openbao"

    # --- accès ---
    def _connexion(self) -> str:
        """Jeton de l'application : fixe (mode dev), ou par AppRole, renouvelé avant son échéance."""
        if self._jeton and time.monotonic() < self._expire_jeton:
            return self._jeton
        reponse = self._appel("/v1/auth/approle/login", {"role_id": self._role_id, "secret_id": self._secret_id},
                              authentifie=False)
        auth = reponse.get("auth") or {}
        if not auth.get("client_token"):
            raise Indisponible("OpenBao : connexion AppRole refusée")
        self._jeton = str(auth["client_token"])
        # Renouvelé aux quatre cinquièmes de sa durée : jamais présenté après son échéance.
        self._expire_jeton = time.monotonic() + max(1.0, 0.8 * int(auth.get("lease_duration") or 3600))
        return self._jeton

    def _appel(self, chemin: str, corps: dict, authentifie: bool = True) -> dict:
        try:
            return self._appel_une_fois(chemin, corps, authentifie)
        except _Refus:
            if not authentifie or self._jeton_fixe:
                raise
            # Jeton AppRole refusé (expiré ou révoqué) : une seule reconnexion, puis la même
            # requête. Un accès coupé refuse aussi la reconnexion : 503, jamais de clair.
            return self._appel_une_fois(chemin, corps, authentifie)

    def _appel_une_fois(self, chemin: str, corps: dict, authentifie: bool) -> dict:
        entetes = {"Content-Type": "application/json"}
        if authentifie:
            entetes["X-Vault-Token"] = self._connexion()
        requete = urllib.request.Request(self._adresse + chemin, data=json.dumps(corps).encode("utf-8"),
                                         headers=entetes, method="POST")
        try:
            with urllib.request.urlopen(requete, timeout=_DELAI_S) as reponse:
                return json.loads(reponse.read() or b"{}")
        except urllib.error.HTTPError as exc:
            if exc.code in (401, 403, 503):
                # Accès révoqué ou coffre scellé : plus rien ne doit être servi depuis la mémoire.
                self.vider()
                if not self._jeton_fixe:
                    self._jeton, self._expire_jeton = "", 0.0
                classe = _Refus if exc.code in (401, 403) else Indisponible
                raise classe(f"OpenBao : accès refusé ou coffre scellé ({exc.code})") from None
            if not authentifie:
                # Connexion AppRole refusée (secret-id détruit : OpenBao répond 400) : l'accès
                # est coupé, pas la donnée altérée. 503, et rien ne reste en mémoire.
                self.vider()
                raise Indisponible(f"OpenBao : connexion AppRole refusée ({exc.code})") from None
            raise Integrite(f"OpenBao : requête refusée ({exc.code})") from None
        except (urllib.error.URLError, TimeoutError, OSError, ValueError):
            raise Indisponible("OpenBao injoignable") from None

    # --- cache court ---
    def vider(self) -> None:
        with self._verrou:
            for cle, _ in self._cache.values():
                cle.effacer()
            self._cache.clear()

    def _en_cache(self, enveloppee: CleEnveloppee) -> CleDonnees | None:
        if not self._ttl:
            return None
        with self._verrou:
            trouvee = self._cache.get(bytes(enveloppee))
            if trouvee is None:
                return None
            cle, echeance = trouvee
            if time.monotonic() >= echeance:
                del self._cache[bytes(enveloppee)]
                cle.effacer()
                return None
            return CleDonnees(cle.octets())

    def _garder(self, enveloppee: CleEnveloppee, cle: CleDonnees) -> None:
        if not self._ttl:
            return
        with self._verrou:
            if len(self._cache) >= _CACHE_MAX:
                plus_ancienne = min(self._cache, key=lambda k: self._cache[k][1])
                self._cache.pop(plus_ancienne)[0].effacer()
            self._cache[bytes(enveloppee)] = (CleDonnees(cle.octets()), time.monotonic() + self._ttl)

    def oublier(self, cle: CleEnveloppee) -> None:
        with self._verrou:
            trouvee = self._cache.pop(bytes(cle), None)
        if trouvee is not None:
            trouvee[0].effacer()

    # --- port ---
    def nouvelle_cle(self) -> tuple[CleDonnees, CleEnveloppee]:
        data = self._appel(f"/v1/transit/datakey/plaintext/{self._cle}", {"bits": 256}).get("data") or {}
        try:
            cle = CleDonnees(base64.b64decode(data["plaintext"]))
            enveloppee = CleEnveloppee(str(data["ciphertext"]).encode("ascii"))
        except (KeyError, ValueError, TypeError):
            raise Integrite("OpenBao : réponse de datakey illisible") from None
        self._garder(enveloppee, cle)
        return cle, enveloppee

    def desenvelopper(self, cle: CleEnveloppee) -> CleDonnees:
        deja = self._en_cache(cle)
        if deja is not None:
            return deja
        self.desenveloppements += 1
        data = self._appel(f"/v1/transit/decrypt/{self._cle}", {"ciphertext": bytes(cle).decode("ascii")}).get("data") or {}
        try:
            ouverte = CleDonnees(base64.b64decode(data["plaintext"]))
        except (KeyError, ValueError, TypeError):
            raise Integrite("OpenBao : réponse de decrypt illisible") from None
        self._garder(cle, ouverte)
        return ouverte

    def reenvelopper(self, cle: CleEnveloppee) -> CleEnveloppee | None:
        data = self._appel(f"/v1/transit/rewrap/{self._cle}", {"ciphertext": bytes(cle).decode("ascii")}).get("data") or {}
        nouvelle = CleEnveloppee(str(data.get("ciphertext", "")).encode("ascii"))
        if not nouvelle or nouvelle.version_maitresse() == CleEnveloppee(cle).version_maitresse():
            return None  # déjà sous la version courante : rien à réécrire (rejouable)
        return nouvelle

    def indexer(self, contexte: str, valeur: str) -> str | None:
        """`transit/hmac/<clé d'index>/sha2-256` : la clé ne quitte jamais OpenBao. Elle ne tourne
        pas (importée sans rotation) : l'index reste `vault:v1:…`, donc stable."""
        entree = base64.b64encode(entree_index(contexte, valeur)).decode("ascii")
        data = self._appel(f"/v1/transit/hmac/{self._cle_index}/sha2-256", {"input": entree}).get("data") or {}
        index = data.get("hmac")
        if not isinstance(index, str) or not index.startswith("vault:"):
            raise Integrite("OpenBao : réponse de hmac illisible")
        return index
