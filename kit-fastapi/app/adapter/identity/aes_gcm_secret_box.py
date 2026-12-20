"""Boîte à secrets du second facteur (ADR-003) : AES-256-GCM, bibliothèque `cryptography`.

- chiffré = nonce aléatoire de 96 bits + corps + étiquette de 128 bits ; un nonce par chiffrement ;
- la donnée associée (l'identifiant du compte) est liée au chiffré : recopié sur un autre compte,
  il ne se déchiffre pas ; elle n'est jamais vide ;
- la clé d'instance (`TODO_MFA_KEY`, 32 octets) est tirée sur le serveur, jamais en base ;
  `AesGcmSecretBox(nouvelle, ancienne…)` : la première chiffre, toutes déchiffrent, chacune
  retrouvée par son identifiant (rotation) ;
- l'identifiant de clé est une empreinte courte dérivée par HMAC : il distingue les clés sans
  rien en dire."""
from __future__ import annotations

import hashlib
import hmac
import os

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from app.domain.identity.second_factor import SecretIllisible

TAILLE_CLE = 32
TAILLE_NONCE = 12


def identifiant_de_cle(cle: bytes) -> str:
    return "k" + hmac.new(cle, b"todo-second-facteur-cle", hashlib.sha256).hexdigest()[:23]


class AesGcmSecretBox:
    def __init__(self, *cles: bytes) -> None:
        if not cles:
            raise ValueError("Aucune clé du second facteur.")
        for cle in cles:
            if not isinstance(cle, (bytes, bytearray)) or len(cle) != TAILLE_CLE:
                raise ValueError("Une clé du second facteur fait 32 octets.")
        self._cles = {identifiant_de_cle(bytes(c)): AESGCM(bytes(c)) for c in reversed(cles)}
        self.cle_id = identifiant_de_cle(bytes(cles[0]))
        self._courante = AESGCM(bytes(cles[0]))

    @staticmethod
    def _donnee(donnee_associee: bytes) -> bytes:
        if not donnee_associee:
            raise ValueError("La donnée associée (le compte) n'est jamais vide.")
        return bytes(donnee_associee)

    def chiffrer(self, clair: bytes, donnee_associee: bytes) -> tuple[bytes, str]:
        donnee = self._donnee(donnee_associee)
        nonce = os.urandom(TAILLE_NONCE)
        return nonce + self._courante.encrypt(nonce, bytes(clair), donnee), self.cle_id

    def dechiffrer(self, chiffre: bytes, cle_id: str, donnee_associee: bytes) -> bytes:
        donnee = self._donnee(donnee_associee)
        aes = self._cles.get(cle_id)
        if aes is None or len(chiffre) < TAILLE_NONCE + 16:
            raise SecretIllisible()
        brut = bytes(chiffre)
        try:
            return aes.decrypt(brut[:TAILLE_NONCE], brut[TAILLE_NONCE:], donnee)
        except InvalidTag:
            raise SecretIllisible() from None
