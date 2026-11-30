"""Portefeuille du cockpit : le collecteur qui lit le registre de chaque produit (ADR-007 de kit-actix, point 2).

Le portefeuille agrège, il ne décide pas. Chaque produit garde sa source de vérité, le registre
d'état commité dans son dépôt ; le collecteur n'en lit que le bloc « En-tête machine »
(pilote/state.template.md), en lecture seule, et n'en rend que des valeurs de forme fermée :
une énumération, une date, un nom court, un compte. Une valeur hors forme est ignorée, jamais
relayée : le texte libre du registre (prochaine action, question d'un arbitrage, journal, noms du
tableau des rôles) ne sort pas du dépôt.

Qui tranche un arbitrage vient de produits.json (le PO du produit), pas du registre.
"""
from __future__ import annotations

import json
import os
import re
from dataclasses import dataclass
from datetime import date
from pathlib import Path

REGISTRES = ("PROJET.md", "RELEASE.md", "RETROFIT.md")
TAILLE_MAX = 256 * 1024
PORTES = ("nouveau", "retrofit", "release", "exploitation", "export", "decommissionnement")
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
NOM_GATE = re.compile(r"^[a-z0-9][a-z0-9-]{0,40}$")
VERSION = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._+-]{0,39}$")
PHASE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]{0,11}$")
BLOC = re.compile(r"^```foyer-etat[ \t]*\n(.*?)^```", re.M | re.S)
KIT_ORIGINE = re.compile(r"^(kit-[a-z0-9-]{1,20}) @ ([0-9a-f]{7,40})$")
# Première ligne d'une entrée du journal des évolutions d'un kit, et son marqueur de catégorie.
ENTREE = re.compile(r"^- (🔒⚠️|🔒|⚠️|➕) ")
# Les rôles qui répondent à une échéance (ADR-007, point 3) : sans eux, un produit en exploitation
# est rouge au portefeuille.
COUVERTURE = ("mainteneur-securite", "platform-engineer")


@dataclass(frozen=True)
class Seuils:
    """Seuils d'alerte, par défaut ceux de l'ADR-007 ; à recaler au premier mois (point ouvert)."""
    rouge_jours: int = 1          # une porte bloquée sur un rouge depuis plus d'un jour
    echeance_jours: int = 7       # une échéance d'export ou de correctif approche
    destruction_jours: int = 30   # une date de destruction d'archive approche

    @classmethod
    def depuis_env(cls) -> "Seuils":
        def entier(nom: str, defaut: int) -> int:
            try:
                return max(0, int(os.environ.get(nom, defaut)))
            except ValueError:
                return defaut
        return cls(entier("COCKPIT_SEUIL_ROUGE_JOURS", 1), entier("COCKPIT_SEUIL_ECHEANCE_JOURS", 7),
                   entier("COCKPIT_SEUIL_DESTRUCTION_JOURS", 30))


def _date(v: str) -> date | None:
    if not DATE.match(v):
        return None
    try:
        return date.fromisoformat(v)
    except ValueError:
        return None


def _liste(v: str, motif: re.Pattern, permis: tuple[str, ...] | None = None) -> list[str] | None:
    elements = [x.strip() for x in v.split(",") if x.strip()]
    if not elements or any(not motif.match(x) or (permis and x not in permis) for x in elements):
        return None
    return list(dict.fromkeys(elements))


def lire_entete(depot: Path) -> tuple[str, dict[str, str]]:
    """Le statut de lecture du registre, et les paires clé : valeur brutes de son en-tête machine."""
    trouves = [depot / n for n in REGISTRES if (depot / n).is_file() or (depot / n).is_symlink()]
    if not trouves:
        return "absent", {}
    if len(trouves) > 1:
        return "ambigu", {}       # on ne choisit pas entre deux registres : le PO tranche
    chemin = trouves[0]
    if chemin.is_symlink():
        return "refuse", {}       # un lien pourrait pointer hors du dépôt
    try:
        if chemin.stat().st_size > TAILLE_MAX:
            return "trop-long", {}
        texte = chemin.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return "illisible", {}
    m = BLOC.search(texte)
    if not m:
        return "sans-en-tete", {}
    paires: dict[str, str] = {}
    for ligne in m.group(1).splitlines():
        cle, sep, valeur = ligne.partition(":")
        if sep and re.fullmatch(r"[a-z-]{1,40}", cle.strip()):
            paires.setdefault(cle.strip(), valeur.strip())
    return "lu", paires


def interpreter(paires: dict[str, str]) -> dict:
    """Chaque clé connue, validée par sa forme ; « — », vide ou hors forme : None (non renseigné)."""
    def val(cle: str) -> str:
        v = paires.get(cle, "")
        return "" if v in ("", "—", "-") else v

    portes = _liste(val("portes"), re.compile(r"^[a-z]+$"), PORTES) or []
    rouges = val("gates-rouges")
    gates_rouges = [] if rouges == "aucun" else (_liste(rouges, NOM_GATE) or [])

    def forme(cle: str, motif: re.Pattern) -> str | None:
        v = val(cle)
        return v if motif.match(v) else None

    def choix(cle: str, permis: tuple[str, ...]) -> str | None:
        v = val(cle)
        return v if v in permis else None

    def jour(cle: str) -> str | None:
        d = _date(val(cle))
        return d.isoformat() if d else None

    m_kit = KIT_ORIGINE.match(val("kit-origine"))
    sortie = {
        "kit": {"nom": m_kit.group(1), "origine": m_kit.group(2)} if m_kit else None,
        "portes": portes, "phase": forme("phase", PHASE), "gates_rouges": gates_rouges,
        "rouge_depuis": jour("rouge-depuis") if gates_rouges else None,
        "version": forme("version", VERSION), "version_precedente": forme("version-precedente", VERSION),
        "precedente_sur_serveur": choix("precedente-sur-serveur", ("oui", "non")),
        "budget_erreur": choix("budget-erreur", ("restant", "epuise")),
        "echeances": {"vulnerabilite": jour("echeance-vulnerabilite"), "export": jour("echeance-export"),
                      "destruction": jour("echeance-destruction")},
    }
    # Une valeur renseignée mais hors forme se signale par le nom de sa clé, jamais par sa valeur :
    # une liste de gates rouges mal écrite ne doit pas masquer une porte bloquée.
    lues = {"portes": portes, "phase": sortie["phase"], "gates-rouges": gates_rouges or rouges == "aucun",
            "rouge-depuis": sortie["rouge_depuis"] or not gates_rouges,
            "version": sortie["version"], "version-precedente": sortie["version_precedente"],
            "precedente-sur-serveur": sortie["precedente_sur_serveur"], "budget-erreur": sortie["budget_erreur"],
            "echeance-vulnerabilite": sortie["echeances"]["vulnerabilite"],
            "echeance-export": sortie["echeances"]["export"], "echeance-destruction": sortie["echeances"]["destruction"],
            "kit-origine": sortie["kit"]}
    sortie["hors_forme"] = [cle for cle, ok in lues.items() if val(cle) and not ok]
    return sortie


def arbitrages_ouverts(journal: Path) -> int:
    """Les arbitrages ouverts et pas encore tranchés dans le journal d'événements du produit."""
    try:
        with journal.open("rb") as f:
            f.seek(max(0, f.seek(0, 2) - TAILLE_MAX))
            lignes = f.read().decode("utf-8", errors="replace").splitlines()
    except OSError:
        return 0
    ouverts: set[str] = set()
    for l in lignes:
        try:
            e = json.loads(l)
        except ValueError:
            continue
        if not isinstance(e, dict) or e.get("type") != "arbitrage" or not NOM_GATE.match(str(e.get("nom", ""))):
            continue
        if e.get("statut") == "ouvert":
            ouverts.add(e["nom"])
        elif e.get("statut") == "tranche":
            ouverts.discard(e["nom"])
    return len(ouverts)


def _entrees(journal: Path) -> dict[str, str] | None:
    """Les entrées d'un journal EVOLUTIONS.md : première ligne → marqueur. None si illisible."""
    try:
        if journal.is_symlink() or not journal.is_file() or journal.stat().st_size > TAILLE_MAX:
            return None
        lignes = journal.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return None
    return {l.strip(): m.group(1) for l in lignes if (m := ENTREE.match(l))}


def kit_manque(depot: Path, foyer: Path, kit: dict | None) -> dict | None:
    """Ce que le projet n'a pas repris de son kit : les entrées du journal du kit courant (Foyer)
    absentes du journal que le projet a reçu avec sa copie (pilote/ADR-evolution-des-kits.md).
    Rend des comptes, jamais le texte des entrées. None : pas de kit au registre, ou journal illisible."""
    if not kit:
        return None
    du_kit = _entrees(foyer / kit["nom"] / "EVOLUTIONS.md")
    du_projet = _entrees(depot / "EVOLUTIONS.md")
    if du_kit is None or du_projet is None:
        return {"etat": "illisible", "correctifs": 0, "evolutions": 0}
    manquees = [marque for ligne, marque in du_kit.items() if ligne not in du_projet]
    correctifs = sum(1 for m in manquees if "🔒" in m)
    return {"etat": "a-reprendre" if manquees else "a-jour", "correctifs": correctifs,
            "evolutions": len(manquees) - correctifs}


def couverture(portes: list[str], astreintes: dict[str, str]) -> dict:
    """Un produit en exploitation sans mainteneur sécurité ou sans astreinte SRE est rouge."""
    if "exploitation" not in portes:
        return {"etat": "non-requise", "manquants": []}
    manquants = [r for r in COUVERTURE if not astreintes.get(r)]
    return {"etat": "rouge" if manquants else "tenue", "manquants": manquants}


def alertes(e: dict, sonde: str | None, couv: dict, aujourdhui: date, s: Seuils,
            kit: dict | None = None) -> list[str]:
    """Les alertes de la table de l'ADR-007, en codes d'une liste fermée."""
    sortie: list[str] = []

    def dans(jour: str | None, n: int) -> bool:
        return jour is not None and (date.fromisoformat(jour) - aujourdhui).days <= n

    if e["gates_rouges"] and e["rouge_depuis"] and (aujourdhui - date.fromisoformat(e["rouge_depuis"])).days > s.rouge_jours:
        sortie.append("porte-bloquee")
    if e["precedente_sur_serveur"] == "non":
        sortie.append("precedente-absente")
    if sonde == "rouge":
        sortie.append("sonde-rouge")
    if e["budget_erreur"] == "epuise":
        sortie.append("budget-epuise")
    if dans(e["echeances"]["vulnerabilite"], s.echeance_jours):
        sortie.append("echeance-vulnerabilite")
    if dans(e["echeances"]["export"], s.echeance_jours):
        sortie.append("echeance-export")
    if dans(e["echeances"]["destruction"], s.destruction_jours):
        sortie.append("echeance-destruction")
    if couv["etat"] == "rouge":
        sortie.append("couverture")
    if kit and kit["correctifs"]:
        sortie.append("correctif-kit")   # un correctif de sécurité du kit n'est pas repris
    if e["hors_forme"]:
        sortie.append("en-tete-hors-forme")
    return sortie


def collecter(depot: Path, po: str, astreintes: dict[str, str], sonde: str | None,
              aujourdhui: date, seuils: Seuils, foyer: Path | None = None) -> dict:
    """La ligne de portefeuille d'un produit."""
    statut, paires = lire_entete(depot)
    e = interpreter(paires)
    couv = couverture(e["portes"], astreintes)
    kit = kit_manque(depot, foyer, e["kit"]) if foyer else None
    return {
        "registre": statut, **e, "sonde": sonde,
        "arbitrages": {"ouverts": arbitrages_ouverts(depot / ".foyer" / "evenements.jsonl"), "tranche_par": po},
        "couverture": couv, "kit_manque": kit,
        "alertes": alertes(e, sonde, couv, aujourdhui, seuils, kit),
    }
