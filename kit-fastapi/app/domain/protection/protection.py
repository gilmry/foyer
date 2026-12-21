"""Protection des données par personne et **effacement cryptographique** (ADR-005) — Python pur.

Chaque personne a sa clé de données. Un champ personnel est chiffré sous la clé de son
propriétaire ; la clé n'est rangée qu'**enveloppée** dans un coffre de clés (base séparée), et
seul le service de clés (OpenBao, moteur `transit`) sait la désenvelopper : la clé maîtresse n'en
sort jamais. Conséquences, qui sont la raison d'être de ce module :

- **une base ou un backend de production volés ne livrent pas les données** : sans le service de
  clés, il n'y a que du chiffré et des clés enveloppées ;
- **effacer une personne, c'est détruire sa clé** : ses données deviennent illisibles partout,
  sauvegardes comprises, sans réécrire les sauvegardes ;
- **sur compromission, on révoque** : l'accès de l'application au service de clés est coupé (tout
  répond 503, jamais de clair), puis les clés des personnes sont renouvelées et les anciennes
  détruites, motif « compromission » au journal.

Deux niveaux, pour servir les deux standards Foyer :

- `Protection.CLAIR` — **anciens standards** : les champs restent en clair, l'effacement est la
  suppression des lignes (les sauvegardes, elles, gardent la donnée : risque assumé) ;
- `Protection.PAR_PERSONNE` — **nouveaux standards** : chiffrement par personne, effacement
  cryptographique, révocation.

Le passage de l'un à l'autre se fait **sans arrêt** : une valeur sans l'en-tête `ENTETE` est une
valeur claire héritée, lue telle quelle et chiffrée à sa prochaine écriture (ou en masse par
`python -m app.accounts protect-existing`)."""
from __future__ import annotations

import base64
import binascii
import re
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from enum import Enum
from typing import Protocol

from .chiffrement import ChiffrementError, Chiffreur, CleDonnees, CleEnveloppee
from .chiffrement import Indisponible as ChiffreurIndisponible

ENTETE = "pp1:"
"""En-tête d'un champ protégé : `pp1:<identifiant de clé>:<chiffré en base64>`."""


class Protection(Enum):
    CLAIR = "clair"
    PAR_PERSONNE = "par-personne"


class ProtectionError(Exception):
    """Erreur de protection."""


class ProtectionIndisponible(ProtectionError):
    """Service de clés ou coffre injoignable, accès révoqué : on refuse (503), jamais de clair."""


class ProtectionIntegrite(ProtectionError):
    """Chiffré altéré, clé d'une autre personne, en-tête illisible (500)."""


def traduire(exc: ChiffrementError) -> ProtectionError:
    if isinstance(exc, ChiffreurIndisponible):
        return ProtectionIndisponible(str(exc))
    return ProtectionIntegrite(str(exc))


_CLE_ID = re.compile(r"[0-9A-Za-z-]{1,64}")


@dataclass(frozen=True)
class CleId:
    """Identifiant **technique** d'une clé : seul lien entre une donnée chiffrée et sa clé. Il ne
    dit rien de la personne (le journal des destructions ne garde que lui)."""

    valeur: str

    def __post_init__(self) -> None:
        if not isinstance(self.valeur, str) or not _CLE_ID.fullmatch(self.valeur):
            raise ProtectionIntegrite("identifiant de clé invalide")


@dataclass(frozen=True)
class ClePersonne:
    """Clé d'une personne telle que le coffre la range : enveloppée, jamais en clair."""

    id: CleId
    enveloppee: CleEnveloppee


class Motif(Enum):
    EFFACEMENT = "effacement"
    """Droit à l'effacement : la personne part, ses données deviennent illisibles."""
    COMPROMISSION = "compromission"
    """Clé renouvelée : les données ont été réécrites sous la nouvelle clé avant la destruction."""


@dataclass(frozen=True)
class Destruction:
    """Entrée du journal des destructions : l'identifiant technique, la date, la fin de rétention
    du journal et le motif. **Ni personne, ni courriel** : le journal sert à rejouer les
    destructions après la restauration d'une sauvegarde du coffre, pas à savoir qui était là."""

    cle_id: CleId
    detruite_le: datetime
    fin_retention: datetime
    motif: Motif


class CoffreDeCles(Protocol):
    """Port du **coffre de clés** : les clés enveloppées des personnes, dans une base séparée de la
    base métier. Chaque opération reçoit la personne : une clé d'autrui est introuvable."""

    def active(self, personne: str) -> ClePersonne | None: ...

    def trouver(self, personne: str, cle_id: CleId) -> ClePersonne | None: ...

    def creer_active(self, personne: str, cle: ClePersonne, maintenant: datetime) -> ClePersonne:
        """Range `cle` comme clé active **si la personne n'en a pas** ; sinon rend celle qui existe
        (deux premières écritures simultanées ne créent jamais deux clés actives)."""
        ...

    def remplacer_active(self, personne: str, cle: ClePersonne, maintenant: datetime) -> None:
        """Range `cle` comme nouvelle clé active ; les précédentes restent lisibles jusqu'à leur
        destruction (renouvellement)."""
        ...

    def cles(self, personne: str) -> list[CleId]:
        """Toutes les clés de la personne."""
        ...

    def detruire(self, personne: str, destruction: Destruction) -> None:
        """Détruit la clé et inscrit la destruction au journal, dans la même transaction."""
        ...

    def lot(self, apres: CleId | None, limite: int) -> list[tuple[str, ClePersonne]]:
        """Un lot de clés, toutes personnes confondues, par identifiant croissant après `apres`."""
        ...

    def reenvelopper(self, personne: str, cle_id: CleId, ancienne: CleEnveloppee,
                     nouvelle: CleEnveloppee) -> bool:
        """Remplace l'enveloppe d'une clé **seulement** si elle est encore `ancienne` : une clé
        détruite ou renouvelée entre-temps n'est pas ressuscitée."""
        ...

    def rejouer_journal(self) -> int:
        """Détruit de nouveau toute clé que le journal dit détruite (après restauration d'une
        sauvegarde du coffre) ; rend le nombre de lignes du journal relues."""
        ...


@dataclass(frozen=True)
class ChampChiffre:
    cle_id: CleId
    chiffre: bytes


def lire_champ(stocke: str) -> str | ChampChiffre:
    """Forme stockée d'un champ : la valeur claire (anciens standards, ou héritée), ou son chiffré."""
    if not stocke.startswith(ENTETE):
        return stocke
    cle_id, sep, b64 = stocke[len(ENTETE):].partition(":")
    if not sep:
        raise ProtectionIntegrite("en-tête de champ illisible")
    try:
        chiffre = base64.b64decode(b64.encode("ascii"), validate=True)
    except (binascii.Error, UnicodeEncodeError, ValueError):
        raise ProtectionIntegrite("chiffré illisible") from None
    return ChampChiffre(CleId(cle_id), chiffre)


def ecrire_champ(cle_id: CleId, chiffre: bytes) -> str:
    return f"{ENTETE}{cle_id.valeur}:{base64.b64encode(chiffre).decode('ascii')}"


@dataclass
class ClesOuvertes:
    """Clés désenveloppées pendant **une** opération (une liste de todos d'une même personne ne
    coûte qu'un appel au service de clés). Effacées à la fin de l'opération ; jamais partagées
    entre requêtes ici (le cache court, s'il est voulu, est un réglage de l'adaptateur OpenBao)."""

    cles: dict[CleId, CleDonnees | None] = field(default_factory=dict)

    def fermer(self) -> None:
        for cle in self.cles.values():
            if cle is not None:
                cle.effacer()
        self.cles.clear()


class Horloge(Protocol):
    def now(self) -> datetime: ...


class Identifiants(Protocol):
    def uuid(self) -> str: ...


@dataclass
class Protecteur:
    """Service de domaine : protège et dévoile les champs d'une personne selon le niveau retenu."""

    niveau: Protection
    chiffreur: Chiffreur
    coffre: CoffreDeCles
    ids: Identifiants
    horloge: Horloge

    def _cle_active(self, personne: str, ouvertes: ClesOuvertes) -> tuple[CleId, CleDonnees]:
        """La clé active de la personne, créée à sa première donnée protégée."""
        cle = self.coffre.active(personne)
        if cle is not None:
            donnees = self._ouvrir(personne, cle.id, ouvertes)
            if donnees is None:
                raise ProtectionIntegrite("clé active introuvable")
            return cle.id, donnees
        try:
            donnees, enveloppee = self.chiffreur.nouvelle_cle()
        except ChiffrementError as exc:
            raise traduire(exc) from None
        candidate = ClePersonne(CleId(self.ids.uuid()), enveloppee)
        retenue = self.coffre.creer_active(personne, candidate, self.horloge.now())
        if retenue.id == candidate.id:
            ouvertes.cles[retenue.id] = donnees
            return retenue.id, donnees
        # Une écriture concurrente a créé la clé la première : on prend la sienne.
        donnees.effacer()
        sienne = self._ouvrir(personne, retenue.id, ouvertes)
        if sienne is None:
            raise ProtectionIntegrite("clé active introuvable")
        return retenue.id, sienne

    def _ouvrir(self, personne: str, cle_id: CleId, ouvertes: ClesOuvertes) -> CleDonnees | None:
        """Désenveloppe une clé de la personne ; None si elle a été détruite."""
        if cle_id in ouvertes.cles:
            return ouvertes.cles[cle_id]
        cle = self.coffre.trouver(personne, cle_id)
        try:
            donnees = self.chiffreur.desenvelopper(cle.enveloppee) if cle is not None else None
        except ChiffrementError as exc:
            raise traduire(exc) from None
        ouvertes.cles[cle_id] = donnees
        return donnees

    def proteger(self, personne: str, contexte: str, clair: str, ouvertes: ClesOuvertes) -> str:
        """Forme à stocker d'un champ de `personne`."""
        if self.niveau is Protection.CLAIR:
            return clair
        cle_id, cle = self._cle_active(personne, ouvertes)
        try:
            return ecrire_champ(cle_id, self.chiffreur.chiffrer_champ(cle, contexte, clair))
        except ChiffrementError as exc:
            raise traduire(exc) from None

    def devoiler(self, personne: str, contexte: str, stocke: str, ouvertes: ClesOuvertes) -> str | None:
        """Valeur claire d'un champ stocké de `personne` ; None si sa clé a été détruite (la donnée
        n'existe plus). Une valeur claire héritée est rendue telle quelle."""
        champ = lire_champ(stocke)
        if isinstance(champ, str):
            return champ
        if self.niveau is Protection.CLAIR:
            # Jamais prise pour effacée : la protection a été désactivée par erreur.
            raise ProtectionIndisponible("donnée protégée par personne alors que la protection est désactivée")
        cle = self._ouvrir(personne, champ.cle_id, ouvertes)
        if cle is None:
            return None
        try:
            return self.chiffreur.dechiffrer_champ(cle, contexte, champ.chiffre)
        except ChiffrementError as exc:
            raise traduire(exc) from None

    def sceller_octets(self, personne: str, contexte: str, clair: bytes) -> tuple[CleId, bytes]:
        """Chiffre des octets (un secret, pas un champ texte) sous la clé active de la personne ;
        rend l'identifiant de la clé et le chiffré (nonce ‖ corps ‖ étiquette)."""
        ouvertes = ClesOuvertes()
        try:
            cle_id, cle = self._cle_active(personne, ouvertes)
            texte = base64.b64encode(clair).decode("ascii")
            return cle_id, self.chiffreur.chiffrer_champ(cle, contexte, texte)
        except ChiffrementError as exc:
            raise traduire(exc) from None
        finally:
            ouvertes.fermer()

    def ouvrir_octets(self, personne: str, contexte: str, cle_id: CleId, chiffre: bytes) -> bytes | None:
        """Inverse de `sceller_octets` ; None si la clé a été détruite."""
        ouvertes = ClesOuvertes()
        try:
            cle = self._ouvrir(personne, cle_id, ouvertes)
            if cle is None:
                return None
            return base64.b64decode(self.chiffreur.dechiffrer_champ(cle, contexte, chiffre).encode("ascii"))
        except ChiffrementError as exc:
            raise traduire(exc) from None
        finally:
            ouvertes.fermer()

    def indexer(self, contexte: str, valeur: str) -> str:
        """Clé de recherche d'une valeur (le courriel) : la valeur elle-même aux anciens standards,
        son index aveugle aux nouveaux. Un service de clés sans clé d'index est un refus, jamais
        un repli sur le clair."""
        if self.niveau is Protection.CLAIR:
            return valeur
        try:
            index = self.chiffreur.indexer(contexte, valeur)
        except ChiffrementError as exc:
            raise traduire(exc) from None
        if index is None:
            raise ProtectionIndisponible("index aveugle exigé, mais le service de clés n'en calcule pas")
        return index

    def a_reecrire(self, stocke: str, active: CleId | None) -> bool:
        """Faut-il réécrire ce champ ? Oui s'il est clair alors que la protection est active, ou
        chiffré sous une autre clé que l'active (renouvellement en cours)."""
        if self.niveau is Protection.CLAIR:
            return False
        try:
            champ = lire_champ(stocke)
        except ProtectionError:
            return False
        return isinstance(champ, str) or champ.cle_id != active

    def renouveler(self, personne: str, ouvertes: ClesOuvertes) -> tuple[CleId, list[CleId]]:
        """Ouvre une nouvelle clé active (renouvellement après compromission) ; rend les clés à
        détruire une fois les données réécrites."""
        anciennes = self.coffre.cles(personne)
        try:
            donnees, enveloppee = self.chiffreur.nouvelle_cle()
        except ChiffrementError as exc:
            raise traduire(exc) from None
        nouvelle = ClePersonne(CleId(self.ids.uuid()), enveloppee)
        self.coffre.remplacer_active(personne, nouvelle, self.horloge.now())
        ouvertes.cles[nouvelle.id] = donnees
        return nouvelle.id, anciennes

    def detruire(self, personne: str, cle_id: CleId, motif: Motif, retention: timedelta) -> None:
        """Détruit une clé : le cache l'oublie **d'abord**, puis le coffre la supprime et inscrit
        la destruction au journal (gardé `retention`)."""
        cle = self.coffre.trouver(personne, cle_id)
        if cle is not None:
            self.chiffreur.oublier(cle.enveloppee)
        maintenant = self.horloge.now()
        self.coffre.detruire(personne, Destruction(cle_id, maintenant, maintenant + retention, motif))

    def detruire_tout(self, personne: str, motif: Motif, retention: timedelta) -> int:
        """Détruit toutes les clés de la personne ; rend leur nombre."""
        cles = self.coffre.cles(personne)
        for cle_id in cles:
            self.detruire(personne, cle_id, motif, retention)
        return len(cles)


class SansCoffre:
    """Coffre des anciens standards : aucune clé, jamais. Toute lecture d'un champ protégé échoue
    (indisponible) plutôt que de faire passer une donnée chiffrée pour effacée."""

    def active(self, personne: str) -> ClePersonne | None:
        return None

    def trouver(self, personne: str, cle_id: CleId) -> ClePersonne | None:
        return None

    def creer_active(self, personne: str, cle: ClePersonne, maintenant: datetime) -> ClePersonne:
        raise ProtectionIndisponible("aucun coffre de clés en protection claire")

    def remplacer_active(self, personne: str, cle: ClePersonne, maintenant: datetime) -> None:
        raise ProtectionIndisponible("aucun coffre de clés en protection claire")

    def cles(self, personne: str) -> list[CleId]:
        return []

    def detruire(self, personne: str, destruction: Destruction) -> None:
        return None

    def lot(self, apres: CleId | None, limite: int) -> list[tuple[str, ClePersonne]]:
        return []

    def reenvelopper(self, personne: str, cle_id: CleId, ancienne: CleEnveloppee,
                     nouvelle: CleEnveloppee) -> bool:
        return False

    def rejouer_journal(self) -> int:
        return 0
