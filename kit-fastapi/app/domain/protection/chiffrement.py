"""Port `Chiffreur` — chiffrement par enveloppe (ADR-005, repris d'ADR-002 de kit-actix).

Chaque personne reçoit sa propre **clé de données**. Elle chiffre les champs, puis elle n'est
conservée qu'**enveloppée** (chiffrée par une clé maîtresse que le kit ne voit pas forcément : en
mémoire, ou dans le moteur `transit` d'OpenBao).

Adaptateurs : `SansEffet` (clair), `Local` (AES-256-GCM, développement seulement), `OpenBao`
(transit, cache court réglable), dans `app/adapter/protection/chiffreurs.py`."""
from __future__ import annotations

import re
from typing import Protocol


class CleDonnees:
    """Clé de données en clair. Jamais persistée, jamais affichée ; effacée par `effacer()`."""

    __slots__ = ("_octets",)

    def __init__(self, octets: bytes | bytearray) -> None:
        self._octets = bytearray(octets)

    def octets(self) -> bytes:
        return bytes(self._octets)

    def effacer(self) -> None:
        for i in range(len(self._octets)):
            self._octets[i] = 0

    def __repr__(self) -> str:
        return "CleDonnees(***)"

    __str__ = __repr__

    def __eq__(self, autre: object) -> bool:
        return isinstance(autre, CleDonnees) and autre._octets == self._octets

    __hash__ = None  # type: ignore[assignment]


_VERSION = re.compile(rb"vault:v(\d+):")


class CleEnveloppee(bytes):
    """Clé de données enveloppée : la seule forme sous laquelle elle est persistée."""

    def version_maitresse(self) -> int | None:
        """Version de la clé maîtresse qui l'a enveloppée (`vault:vN:…` d'OpenBao) ; None pour
        une variante sans versions."""
        m = _VERSION.match(self)
        return int(m.group(1)) if m else None


class ChiffrementError(Exception):
    """Erreur de chiffrement, traduite en code HTTP par l'adaptateur."""


class Indisponible(ChiffrementError):
    """Le service de clés ne répond pas, ou l'accès est révoqué : on refuse (503), jamais de clair."""


class Integrite(ChiffrementError):
    """Chiffré altéré, mauvaise clé ou mauvais contexte (500)."""


class Chiffreur(Protocol):
    """Port de chiffrement par enveloppe.

    `contexte` lie un chiffré à son emplacement (identifiant et nom du champ) : un champ copié d'un
    todo vers un autre, ou d'un champ vers un autre, ne se déchiffre plus."""

    @property
    def variante(self) -> str:
        """`clair`, `local`, `openbao` ou `openbao-cache`."""
        ...

    def nouvelle_cle(self) -> tuple[CleDonnees, CleEnveloppee]:
        """Engendre une clé de données ; la rend en clair et enveloppée."""
        ...

    def desenvelopper(self, cle: CleEnveloppee) -> CleDonnees: ...

    def chiffrer_champ(self, cle: CleDonnees, contexte: str, clair: str) -> bytes: ...

    def dechiffrer_champ(self, cle: CleDonnees, contexte: str, chiffre: bytes) -> str: ...

    def oublier(self, cle: CleEnveloppee) -> None:
        """Oublie toute copie gardée de cette clé (cache) : appelé avant sa destruction."""
        ...

    def reenvelopper(self, cle: CleEnveloppee) -> CleEnveloppee | None:
        """Réenveloppe la clé sous la version courante de la clé maîtresse, sans jamais la livrer
        en clair (`transit/rewrap`). None : déjà sous la version courante, ou variante sans versions."""
        ...

    def indexer(self, contexte: str, valeur: str) -> str | None:
        """**Index aveugle** d'une valeur (le courriel) : HMAC-SHA-256 de `contexte ‖ 0x00 ‖ valeur`
        sous une clé d'index qui ne sort jamais du service de clés. Déterministe (on retrouve un
        compte par lui), sans rien révéler de la valeur. None : variante sans clé d'index."""
        ...


def entree_index(contexte: str, valeur: str) -> bytes:
    """Entrée de l'index aveugle : le contexte sépare les usages d'une même clé d'index."""
    return contexte.encode("utf-8") + b"\x00" + valeur.encode("utf-8")
