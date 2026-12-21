"""Protection par personne et effacement cryptographique (ADR-005), sans base ni service de clés :
le chiffreur local (AES-256-GCM, clé maîtresse dans le processus) et un coffre en mémoire."""
from __future__ import annotations

import os
from datetime import timedelta

import pytest

from app.adapter.protection.chiffreurs import Local, SansEffet
from app.application.protection.effacer_personne import (
    PHRASE_DE_CONFIRMATION,
    EffacerPersonne,
)
from app.application.protection.proteger_existant import ProtegerExistant
from app.application.protection.reenvelopper_cles import ReenvelopperCles
from app.application.protection.rejouer_journal import RejouerJournal
from app.application.protection.renouveler_cles import RenouvelerCles
from app.application.todo.create_todo import CreateTodo
from app.application.todo.list_todos import ListTodos
from app.domain.identity.account import Account
from app.domain.identity.current_user import CurrentUser
from app.domain.identity.exceptions import AccountValidationError
from app.domain.protection.chiffrement import CleEnveloppee, Indisponible
from app.domain.protection.comptes_proteges import (
    CONTEXTE_INDEX_COURRIEL,
    ComptesProteges,
)
from app.domain.protection.protection import (
    ENTETE,
    Motif,
    Protecteur,
    Protection,
    ProtectionIndisponible,
    ProtectionIntegrite,
    SansCoffre,
)
from app.domain.protection.todos_proteges import TodosProteges
from tests.fakes.fake_clock import FakeClock
from tests.fakes.fake_id_generator import FakeIdGenerator
from tests.fakes.fake_identity import FakeAccountRepository
from tests.fakes.fake_protection import FakeAccountStore, FakeCoffre
from tests.fakes.fake_repository import FakeTodoRepository

A = CurrentUser("compte-a")
B = CurrentUser("compte-b")


class _Ids:
    def __init__(self) -> None:
        self.n = 0

    def uuid(self) -> str:
        self.n += 1
        return f"cle-{self.n}"


def _monde(niveau: Protection = Protection.PAR_PERSONNE, chiffreur=None):
    depot, coffre = FakeTodoRepository(), FakeCoffre()
    chiffreur = chiffreur or Local(os.urandom(32))
    protecteur = Protecteur(niveau, chiffreur, coffre if niveau is Protection.PAR_PERSONNE else SansCoffre(),
                            _Ids(), FakeClock())
    return depot, coffre, protecteur, TodosProteges(depot, protecteur)


def _creer(todos, qui: CurrentUser, titre: str) -> str:
    return CreateTodo(todos, FakeClock(), _Gen(qui)).execute(qui, {"title": titre}).id


class _Gen(FakeIdGenerator):
    def __init__(self, qui: CurrentUser) -> None:
        super().__init__()
        self.qui = qui

    def uuid(self) -> str:
        return f"{self.qui.id()}-{super().uuid()}-{os.urandom(4).hex()}"


def test_le_titre_n_est_range_que_chiffre_et_se_relit() -> None:  # @security SEC-K40
    depot, _, _, todos = _monde()
    tid = _creer(todos, A, "rendez-vous chez le médecin")
    stocke = depot.find(A.id(), tid)
    assert stocke.title.startswith(ENTETE) and "médecin" not in stocke.title
    assert [t["title"] for t in ListTodos(todos).execute(A)] == ["rendez-vous chez le médecin"]


def test_une_personne_une_cle_et_un_chiffre_lie_a_sa_ligne() -> None:  # @security SEC-K40
    depot, coffre, _, todos = _monde()
    t1, t2 = _creer(todos, A, "un"), _creer(todos, A, "deux")
    _creer(todos, B, "trois")
    assert len(coffre.cles(A.id())) == 1 and len(coffre.cles(B.id())) == 1
    # Le chiffré d'une ligne recopié sur une autre ne s'ouvre pas (contexte en donnée associée).
    from dataclasses import replace
    depot._store[t2] = replace(depot._store[t2], title=depot._store[t1].title)
    with pytest.raises(ProtectionIntegrite):
        todos.find(A.id(), t2)


def test_la_cle_d_autrui_est_introuvable() -> None:  # @security SEC-K40
    depot, _, _, todos = _monde()
    ta = _creer(todos, A, "à moi")
    tb = _creer(todos, B, "à toi")
    from dataclasses import replace
    # Le chiffré de B posé sur une ligne de A : la clé de B n'est pas celle de A, rien ne s'ouvre.
    depot._store[ta] = replace(depot._store[ta], title=depot._store[tb].title)
    assert todos.find(A.id(), ta) is None


def test_anciens_standards_le_titre_reste_clair() -> None:  # @edge
    depot, _, _, todos = _monde(Protection.CLAIR, SansEffet())
    tid = _creer(todos, A, "clair")
    assert depot.find(A.id(), tid).title == "clair"
    assert todos.find(A.id(), tid).title == "clair"


def test_un_titre_protege_lu_sans_protection_est_refuse_jamais_pris_pour_efface() -> None:  # @negative
    depot, _, _, todos = _monde()
    tid = _creer(todos, A, "secret")
    _, _, _, sans = _monde(Protection.CLAIR, SansEffet())
    sans.depot = depot
    with pytest.raises(ProtectionIndisponible):
        sans.find(A.id(), tid)


def test_service_de_cles_injoignable_rien_en_clair() -> None:  # @security SEC-K41
    class Coupe(Local):
        def desenvelopper(self, cle):
            raise Indisponible("injoignable")

        def nouvelle_cle(self):
            raise Indisponible("injoignable")

    _depot, coffre, protecteur, todos = _monde()
    tid = _creer(todos, A, "secret")
    protecteur.chiffreur = Coupe(os.urandom(32))
    with pytest.raises(ProtectionIndisponible):
        todos.find(A.id(), tid)
    with pytest.raises(ProtectionIndisponible):
        _creer(todos, B, "nouveau")
    assert coffre.cles(B.id()) == []


def test_effacer_detruit_les_cles_puis_le_compte_et_journalise_sans_personne() -> None:  # @security SEC-K42
    depot, coffre, protecteur, todos = _monde()
    accounts = FakeAccountRepository()
    accounts.add(Account(A.id(), "a@exemple.invalid", "h", FakeClock().now()))
    tid = _creer(todos, A, "à effacer")
    stocke_avant = depot.find(A.id(), tid).title
    resultat = EffacerPersonne(accounts, protecteur).execute(A.id(), PHRASE_DE_CONFIRMATION)
    assert resultat == {"erased": True, "keysDestroyed": 1}
    assert accounts.find(A.id()) is None and coffre.cles(A.id()) == []
    # Une sauvegarde de la base métier garde le chiffré : il ne s'ouvre plus.
    assert depot.find(A.id(), tid).title == stocke_avant
    assert todos.find(A.id(), tid) is None
    (entree,) = coffre.journal
    assert entree.motif is Motif.EFFACEMENT
    assert A.id() not in repr(entree) and "exemple" not in repr(entree)
    assert entree.fin_retention - entree.detruite_le == timedelta(days=365)


@pytest.mark.parametrize("phrase", ["", "effacer", "EFFACER MON COMPTE", None])
def test_effacer_exige_la_phrase(phrase) -> None:  # @negative
    _, coffre, protecteur, todos = _monde()
    accounts = FakeAccountRepository()
    accounts.add(Account(A.id(), "a@exemple.invalid", "h", FakeClock().now()))
    _creer(todos, A, "reste")
    with pytest.raises(AccountValidationError):
        EffacerPersonne(accounts, protecteur).execute(A.id(), phrase)
    assert accounts.find(A.id()) is not None and len(coffre.cles(A.id())) == 1


def test_renouveler_reecrit_puis_detruit_les_anciennes_cles() -> None:  # @security SEC-K43
    depot, coffre, protecteur, todos = _monde()
    tid = _creer(todos, A, "à garder")
    (ancienne,) = coffre.cles(A.id())
    store = FakeAccountStore()
    comptes = ComptesProteges(store, protecteur)
    comptes.add(Account(A.id(), "a@exemple.invalid", "h", FakeClock().now()))
    assert RenouvelerCles(todos, comptes).execute(A.id()) == 1
    (nouvelle,) = coffre.cles(A.id())
    assert nouvelle != ancienne and f":{nouvelle.valeur}:" in depot.find(A.id(), tid).title
    # Le courriel a été rechiffré avant la destruction : le compte se retrouve toujours.
    assert f":{nouvelle.valeur}:" in store.find(A.id()).email
    assert comptes.find_by_email("a@exemple.invalid").id == A.id()
    assert todos.find(A.id(), tid).title == "à garder"
    assert [d.motif for d in coffre.journal] == [Motif.COMPROMISSION]


def test_proteger_existant_chiffre_le_clair_herite_et_se_rejoue() -> None:  # @happy
    depot, coffre, protecteur, todos = _monde()
    _, _, _, clairs = _monde(Protection.CLAIR, SansEffet())
    clairs.depot = depot
    tid = _creer(clairs, A, "hérité")
    assert depot.find(A.id(), tid).title == "hérité"
    assert todos.find(A.id(), tid).title == "hérité"  # lu tel quel avant le rétrofit
    store = FakeAccountStore()
    store.add(Account(A.id(), "a@exemple.invalid", "h", FakeClock().now()), "a@exemple.invalid")
    comptes = ComptesProteges(store, protecteur)
    assert comptes.find_by_email("a@exemple.invalid") is None  # l'index clair n'est plus cherché
    bilan = ProtegerExistant(todos, comptes).execute([A.id()])
    assert (bilan.personnes, bilan.courriels, bilan.titres) == (1, 1, 1)
    assert depot.find(A.id(), tid).title.startswith(ENTETE) and store.find(A.id()).email.startswith(ENTETE)
    assert len(coffre.cles(A.id())) == 1  # une seule clé pour le courriel et les titres
    bilan = ProtegerExistant(todos, comptes).execute([A.id()])
    assert (bilan.courriels, bilan.titres) == (0, 0)
    assert todos.find(A.id(), tid).title == "hérité"
    assert comptes.find_by_email("a@exemple.invalid").email == "a@exemple.invalid"


def test_reenvelopper_sous_la_version_courante_sans_ressusciter() -> None:  # @security SEC-K43
    class Versionne(Local):
        """Enveloppe préfixée `vault:vN:` comme OpenBao ; `reenvelopper` passe à la version 2."""

        version = 1

        def nouvelle_cle(self):
            donnees, env = super().nouvelle_cle()
            return donnees, CleEnveloppee(f"vault:v{self.version}:".encode() + env)

        def desenvelopper(self, cle):
            return super().desenvelopper(CleEnveloppee(bytes(cle).split(b":", 2)[2]))

        def reenvelopper(self, cle):
            if cle.version_maitresse() == self.version:
                return None
            return CleEnveloppee(f"vault:v{self.version}:".encode() + bytes(cle).split(b":", 2)[2])

    chiffreur = Versionne(os.urandom(32))
    _, coffre, _, todos = _monde(chiffreur=chiffreur)
    ta, _ = _creer(todos, A, "a"), _creer(todos, B, "b")
    chiffreur.version = 2
    bilan = ReenvelopperCles(chiffreur, coffre, lot=1).execute()
    assert (bilan.cles, bilan.reenveloppees, bilan.version_min, bilan.version_max) == (2, 2, 2, 2)
    assert todos.find(A.id(), ta).title == "a"
    assert ReenvelopperCles(chiffreur, coffre).execute().reenveloppees == 0


def test_rejouer_le_journal_apres_restauration_du_coffre() -> None:  # @security SEC-K42
    _, coffre, protecteur, todos = _monde()
    accounts = FakeAccountRepository()
    tid = _creer(todos, A, "parti")
    sauvegarde = dict(coffre._cles)
    EffacerPersonne(accounts, protecteur).execute(A.id())
    coffre._cles.update(sauvegarde)  # restauration d'une sauvegarde du coffre antérieure
    assert todos.find(A.id(), tid) is not None
    assert RejouerJournal(coffre).execute() == 1
    assert todos.find(A.id(), tid) is None


def _comptes(niveau: Protection = Protection.PAR_PERSONNE, chiffreur=None):
    _, coffre, protecteur, _ = _monde(niveau, chiffreur)
    store = FakeAccountStore()
    return store, coffre, protecteur, ComptesProteges(store, protecteur)


def test_le_courriel_n_est_range_que_chiffre_et_retrouve_par_son_index_aveugle() -> None:  # @security SEC-K44
    store, _coffre, _protecteur, comptes = _comptes()
    assert comptes.add(Account(A.id(), "a@exemple.invalid", "h", FakeClock().now()))
    stocke, index = store.comptes[A.id()]
    assert stocke.email.startswith(ENTETE) and "exemple" not in stocke.email
    assert index.startswith("vault:v1:") and "exemple" not in index
    assert comptes.find_by_email("a@exemple.invalid").email == "a@exemple.invalid"
    assert comptes.find(A.id()).email == "a@exemple.invalid"
    assert comptes.find_by_email("b@exemple.invalid") is None
    # Même courriel, même index : l'unicité tient sans jamais ranger le clair.
    assert not comptes.add(Account(B.id(), "a@exemple.invalid", "h", FakeClock().now()))


def test_l_index_aveugle_est_deterministe_et_separe_par_contexte() -> None:  # @security SEC-K44
    local = Local(os.urandom(32))
    a = local.indexer(CONTEXTE_INDEX_COURRIEL, "a@exemple.invalid")
    assert local.indexer(CONTEXTE_INDEX_COURRIEL, "a@exemple.invalid") == a
    assert local.indexer(CONTEXTE_INDEX_COURRIEL, "b@exemple.invalid") != a
    assert local.indexer("autre", "a@exemple.invalid") != a
    assert Local(os.urandom(32)).indexer(CONTEXTE_INDEX_COURRIEL, "a@exemple.invalid") != a
    assert SansEffet().indexer(CONTEXTE_INDEX_COURRIEL, "a@exemple.invalid") is None


def test_sans_cle_d_index_refus_jamais_de_repli_sur_le_clair() -> None:  # @negative SEC-K44
    class SansIndex(Local):
        def indexer(self, contexte, valeur):
            return None
    store, _, _, comptes = _comptes(chiffreur=SansIndex(os.urandom(32)))
    with pytest.raises(ProtectionIndisponible):
        comptes.add(Account(A.id(), "a@exemple.invalid", "h", FakeClock().now()))
    with pytest.raises(ProtectionIndisponible):
        comptes.find_by_email("a@exemple.invalid")
    assert store.comptes == {}


def test_anciens_standards_l_index_est_le_courriel() -> None:  # @edge
    store, _, _, comptes = _comptes(Protection.CLAIR, SansEffet())
    comptes.add(Account(A.id(), "a@exemple.invalid", "h", FakeClock().now()))
    assert store.comptes[A.id()][0].email == "a@exemple.invalid" and store.comptes[A.id()][1] == "a@exemple.invalid"
    assert comptes.find_by_email("a@exemple.invalid").id == A.id()


def test_compte_dont_la_cle_est_detruite_introuvable() -> None:  # @security SEC-K44
    store, _coffre, protecteur, comptes = _comptes()
    comptes.add(Account(A.id(), "a@exemple.invalid", "h", FakeClock().now()))
    sauvegarde = dict(store.comptes)
    EffacerPersonne(comptes, protecteur).execute(A.id(), PHRASE_DE_CONFIRMATION)
    store.comptes = sauvegarde  # la sauvegarde de la base métier est restaurée
    assert comptes.find_by_email("a@exemple.invalid") is None
    assert comptes.find(A.id()) is None


def test_le_secret_totp_est_scelle_sous_la_cle_de_sa_personne_et_s_efface_avec_elle() -> None:  # @security SEC-K45
    from app.adapter.identity.aes_gcm_secret_box import AesGcmSecretBox
    from app.domain.identity.second_factor import SecretIllisible
    from app.domain.protection.boite_par_personne import BoiteParPersonne
    _, coffre, protecteur, _ = _monde()
    boite = BoiteParPersonne(protecteur)
    secret = os.urandom(20)
    chiffre, cle_id = boite.chiffrer(secret, A.id().encode())
    (cle_a,) = coffre.cles(A.id())
    assert cle_id == f"pp:{cle_a.valeur}" and secret not in chiffre and len(chiffre) >= 48
    assert boite.dechiffrer(chiffre, cle_id, A.id().encode()) == secret
    with pytest.raises(SecretIllisible):  # recopié sur un autre compte : illisible
        boite.dechiffrer(chiffre, cle_id, B.id().encode())
    # Transition : un secret enrôlé sous la clé d'instance se relit par l'ancienne boîte seulement.
    instance = AesGcmSecretBox(os.urandom(32))
    ancien, ancien_id = instance.chiffrer(secret, A.id().encode())
    with pytest.raises(SecretIllisible):
        boite.dechiffrer(ancien, ancien_id, A.id().encode())
    assert BoiteParPersonne(protecteur, instance).dechiffrer(ancien, ancien_id, A.id().encode()) == secret
    # Effacement : la clé détruite emporte le secret, sauvegardes comprises.
    protecteur.detruire_tout(A.id(), Motif.EFFACEMENT, timedelta(days=1))
    with pytest.raises(SecretIllisible):
        boite.dechiffrer(chiffre, cle_id, A.id().encode())


def test_secret_totp_sans_service_de_cles_refus() -> None:  # @negative SEC-K45
    from app.domain.protection.boite_par_personne import BoiteParPersonne

    class Injoignable(Local):
        def nouvelle_cle(self):
            raise Indisponible("injoignable")
    _, coffre, protecteur, _ = _monde(chiffreur=Injoignable(os.urandom(32)))
    with pytest.raises(ProtectionIndisponible):
        BoiteParPersonne(protecteur).chiffrer(os.urandom(20), A.id().encode())
    assert coffre.cles(A.id()) == []
