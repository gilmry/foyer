"""Boîte à secrets du second facteur **par personne** (ADR-005 §10) — Python pur.

Sous `TODO_PROTECTION=par-personne`, le secret TOTP est chiffré par le `Chiffreur`, sous la clé
de **sa** personne (contexte `compte:<id>:totp`) : il s'efface avec elle, sauvegardes comprises,
et un backend volé ne le livre pas sans le service de clés. Aucune clé d'instance n'est alors
nécessaire (`TODO_MFA_KEY` facultative).

Transition sans arrêt : un secret enrôlé avant, sous la clé d'instance (`TODO_MFA_KEY`), se relit
encore par l'ancienne boîte si elle est fournie ; tout nouvel enrôlement passe par la personne.
L'identifiant de clé rangé (`key_id`) dit laquelle : `pp:<clé de la personne>` ou `k…`."""
from __future__ import annotations

from app.domain.identity.ports import SecretBox
from app.domain.identity.second_factor import SecretIllisible

from .protection import CleId, Protecteur, ProtectionIntegrite

PREFIXE = "pp:"


def contexte_totp(account_id: str) -> str:
    return f"compte:{account_id}:totp"


class BoiteParPersonne:
    """Implémente `SecretBox` ; la donnée associée est l'identifiant du compte, donc la personne."""

    def __init__(self, protecteur: Protecteur, ancienne: SecretBox | None = None) -> None:
        self._protecteur = protecteur
        self._ancienne = ancienne

    @staticmethod
    def _personne(donnee_associee: bytes) -> str:
        if not donnee_associee:
            raise ValueError("La donnée associée (le compte) n'est jamais vide.")
        return bytes(donnee_associee).decode("utf-8")

    def chiffrer(self, clair: bytes, donnee_associee: bytes) -> tuple[bytes, str]:
        personne = self._personne(donnee_associee)
        cle_id, chiffre = self._protecteur.sceller_octets(personne, contexte_totp(personne), bytes(clair))
        return chiffre, PREFIXE + cle_id.valeur

    def dechiffrer(self, chiffre: bytes, cle_id: str, donnee_associee: bytes) -> bytes:
        personne = self._personne(donnee_associee)
        if not cle_id.startswith(PREFIXE):
            if self._ancienne is None:
                raise SecretIllisible()
            return self._ancienne.dechiffrer(chiffre, cle_id, donnee_associee)
        try:
            ouvert = self._protecteur.ouvrir_octets(personne, contexte_totp(personne),
                                                    CleId(cle_id[len(PREFIXE):]), bytes(chiffre))
        except ProtectionIntegrite:
            raise SecretIllisible() from None
        if ouvert is None:  # clé détruite : le secret n'existe plus
            raise SecretIllisible()
        return ouvert
