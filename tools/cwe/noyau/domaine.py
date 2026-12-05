"""Domaine pur de la veille CWE-CAPEC : aucune entrée-sortie, aucun réseau, aucune horloge.

Tout ce qui lit un fichier, une URL ou l'heure vit dans `sources.py` (adaptateurs) et `veille.py`
(point d'entrée). Ce module ne reçoit que des données et rend des données : il se teste sans
rien simuler (`tests/test_domaine.py`).

Vocabulaire du gate `mutants` (skills/ADR-mutants-declares.md) : un mutant est **tué** quand un
test rougit, il **survit** quand tous restent verts. Un survivant n'est jamais rejeté : c'est un
trou de preuve, qui devient une story.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

FORME_CWE = re.compile(r"^CWE-[1-9][0-9]*$")
FORME_CAPEC = re.compile(r"^CAPEC-[1-9][0-9]*$")
CHAMPS_SUIVIS = ("Name", "Status", "Description", "RelatedAttackPatterns", "Abstraction")


def cwe(n: str | int) -> str:
    """'79', 79 ou 'CWE-79' → 'CWE-79'."""
    s = str(n).strip()
    return s if s.startswith("CWE-") else f"CWE-{s}"


def capec(n: str | int) -> str:
    s = str(n).strip()
    return s if s.startswith("CAPEC-") else f"CAPEC-{s}"


# ------------------------------------------------------------------ versions et journal


@dataclass
class Ecart:
    ancienne: str
    nouvelle: str
    ajoutees: list[str] = field(default_factory=list)
    retirees: list[str] = field(default_factory=list)
    modifiees: dict[str, list[str]] = field(default_factory=dict)  # CWE → champs changés

    def vide(self) -> bool:
        return not (self.ajoutees or self.retirees or self.modifiees)


def par_id(faiblesses: list[dict]) -> dict[str, dict]:
    return {cwe(f["ID"]): f for f in faiblesses}


def comparer(ancienne: str, avant: list[dict], nouvelle: str, apres: list[dict]) -> Ecart:
    """L'écart entre deux versions du catalogue, sur les champs suivis seulement."""
    a, b = par_id(avant), par_id(apres)
    e = Ecart(ancienne, nouvelle,
              ajoutees=sorted(set(b) - set(a), key=_rang), retirees=sorted(set(a) - set(b), key=_rang))
    for k in sorted(set(a) & set(b), key=_rang):
        champs = [c for c in CHAMPS_SUIVIS if a[k].get(c) != b[k].get(c)]
        if champs:
            e.modifiees[k] = champs
    return e


def _rang(identifiant: str) -> int:
    return int(identifiant.split("-")[1])


def journaliser(e: Ecart, date: str, applicables: set[str]) -> str:
    """Une section Markdown du journal ; les faiblesses applicables à un kit sont marquées ⚑."""
    def nom(k: str) -> str:
        return f"{k} ⚑" if k in applicables else k

    lignes = [f"## {date} — CWE {e.ancienne or '(aucune)'} → {e.nouvelle}", ""]
    if e.vide():
        lignes += ["Aucun changement sur les champs suivis.", ""]
        return "\n".join(lignes)
    if not e.ancienne:
        presentes = [k for k in e.ajoutees if k in applicables]
        lignes += [f"Premier relevé : {len(e.ajoutees)} faiblesses ; {len(presentes)} applicables à un kit "
                   f"présentes au catalogue.", ""]
        return "\n".join(lignes)
    if e.ajoutees:
        lignes.append(f"- **Ajoutées ({len(e.ajoutees)})** : " + ", ".join(nom(k) for k in e.ajoutees))
    if e.retirees:
        lignes.append(f"- **Retirées ({len(e.retirees)})** : " + ", ".join(nom(k) for k in e.retirees))
    if e.modifiees:
        lignes.append(f"- **Modifiées ({len(e.modifiees)})** :")
        for k, champs in e.modifiees.items():
            lignes.append(f"  - {nom(k)} : {', '.join(champs)}")
    touchees = [k for k in e.ajoutees + e.retirees + list(e.modifiees) if k in applicables]
    lignes += ["", f"À relire par les gardiens : {', '.join(touchees)}." if touchees
               else "Aucune faiblesse applicable à un kit n'est touchée.", ""]
    return "\n".join(lignes)


# ------------------------------------------------------------------ index CWE → CAPEC


def indexer(version: str, faiblesses: list[dict], noms_capec: dict[str, str],
            applicables: dict[str, dict]) -> dict:
    """L'index réduit, versionné dans le dépôt : chaque CWE applicable, son nom, ses CAPEC.

    `applicables` : CWE → {"kits": [...], "raison": ...}, lu dans applicables.toml.
    Une CWE applicable absente du catalogue est signalée, jamais inventée.
    """
    toutes = par_id(faiblesses)
    entrees, absentes, depreciees = {}, [], []
    for k in sorted(applicables, key=_rang):
        f = toutes.get(k)
        if f is None:
            absentes.append(k)
            continue
        liees = [capec(n) for n in (f.get("RelatedAttackPatterns") or [])]
        if f.get("Status") == "Deprecated":
            depreciees.append(k)
        entrees[k] = {
            "nom": f.get("Name", ""),
            "statut": f.get("Status", ""),
            "kits": applicables[k].get("kits", []),
            "capec": [{"id": c, "nom": noms_capec.get(c, "")} for c in sorted(liees, key=_rang)],
        }
    return {"version_cwe": version, "faiblesses": entrees, "absentes_du_catalogue": absentes,
            "depreciees": depreciees}


# ------------------------------------------------------------------ couverture d'un projet


@dataclass
class Couverture:
    par_exigence: dict[str, dict] = field(default_factory=dict)  # SEC-… → {mutants, tués, survivants, non_joués, cwe}
    cwe_couvertes: dict[str, list[str]] = field(default_factory=dict)  # CWE → mutants qui la tracent
    orphelines: list[str] = field(default_factory=list)  # CWE applicables sans aucun mutant
    sans_trace: list[str] = field(default_factory=list)  # mutants sans `cwe`
    erreurs: list[str] = field(default_factory=list)  # forme fausse, CWE non applicable ou inconnue

    def taux(self, applicables: int) -> float:
        return 0.0 if applicables == 0 else len(self.cwe_couvertes) / applicables


def verdicts(rapport: list[dict]) -> dict[str, str]:
    """Le rapport du gate `mutants` (mutants.json) → id → verdict."""
    return {r["id"]: r.get("verdict", "") for r in rapport if "id" in r}


def couvrir(mutants: list[dict], rapport: dict[str, str], applicables: set[str], connues: set[str],
            depreciees: set[str] = frozenset()) -> Couverture:
    """Ce qu'un catalogue de mutants couvre, à la lumière du dernier rapport du gate.

    Une CWE n'est **couverte** que si au moins un mutant qui la trace a été **tué** au dernier
    rapport : un mutant déclaré mais jamais joué, ou survivant, ne prouve rien (ADR, point 5).
    """
    c = Couverture()
    for m in mutants:
        mid, exigence = m.get("id", "?"), m.get("protege", "?")
        v = rapport.get(mid, "non joué")
        e = c.par_exigence.setdefault(exigence, {"mutants": 0, "tués": 0, "survivants": 0, "non_joués": 0, "cwe": []})
        e["mutants"] += 1
        e["tués" if v == "tué" else "survivants" if v == "survivant" else "non_joués"] += 1
        traces = m.get("cwe", [])
        if isinstance(traces, str):
            traces = [traces]
        if not traces:
            c.sans_trace.append(mid)
        for t in traces:
            if not FORME_CWE.match(t):
                c.erreurs.append(f"{mid} : `{t}` n'a pas la forme CWE-<n>")
                continue
            if t in depreciees:
                c.erreurs.append(f"{mid} : {t} est dépréciée dans le catalogue CWE ; voir journal-cwe.md")
            elif connues and t not in connues:
                c.erreurs.append(f"{mid} : {t} absente du catalogue CWE en cache")
            elif t not in applicables:
                c.erreurs.append(f"{mid} : {t} n'est pas déclarée applicable à ce kit (applicables.toml)")
            if t not in e["cwe"]:
                e["cwe"].append(t)
            if v == "tué":
                c.cwe_couvertes.setdefault(t, []).append(mid)
        for t in ([m["capec"]] if isinstance(m.get("capec"), str) else m.get("capec", [])):
            if not FORME_CAPEC.match(t):
                c.erreurs.append(f"{mid} : `{t}` n'a pas la forme CAPEC-<n>")
    c.orphelines = sorted(applicables - set(c.cwe_couvertes), key=_rang)
    return c


# ------------------------------------------------------------------ propositions au gardien


def proposer(orphelines: list[str], familles: list[dict], index: dict, kit: str) -> str:
    """Des mutants **candidats** en TOML, à instancier par le gardien du projet.

    Rien n'est écrit dans le catalogue : `fichier` et `avant` restent à poser à la main, ce qui
    rendrait le gate rouge (orphelin) si on recopiait le candidat tel quel. Un candidat n'est
    jamais un mutant déclaré tant qu'un gardien ne l'a pas ancré dans le code et relu.
    """
    faiblesses = index.get("faiblesses", {})
    blocs = ["# Mutants candidats (tools/cwe/veille.py proposer). À INSTANCIER par le gardien :",
             "# poser `fichier`, `avant`, `apres` dans le code du projet, choisir les tests, relire,",
             "# puis recopier dans tests/mutants/catalogue.toml. Ce fichier n'est lu par aucun gate.", ""]
    # Une famille couvre souvent plusieurs CWE (77 et 78, les trois attributs du cookie) :
    # un candidat par famille, qui liste les CWE orphelines qu'il couvrirait.
    par_famille: dict[str, list[str]] = {}
    sans_famille = []
    for k in orphelines:
        fs = [f for f in familles if k in f.get("cwe", []) and kit in f.get("kits", [kit])]
        if not fs:
            sans_famille.append(k)
        for f in fs:
            par_famille.setdefault(f["id"], []).append(k)
    for f in familles:
        cwes = par_famille.get(f["id"])
        if not cwes:
            continue
        liees = sorted({x["id"] for k in cwes for x in faiblesses.get(k, {}).get("capec", [])}, key=_rang)
        # CAPEC de la famille que MITRE lie aussi ; sinon celles de la famille ; sinon celles de MITRE
        retenues = [x for x in f.get("capec", []) if x in liees] or f.get("capec") or liees
        blocs += ["[[candidat]]", f'famille = "{f["id"]}"']
        blocs += [f"# {k} : {faiblesses.get(k, {}).get('nom', '')}" for k in cwes]
        blocs += [
            f"cwe = {_liste(cwes)}",
            f"capec = {_liste(retenues)}",
            f'faute = "{f["faute"]}"',
            f'forme = "{f.get("forme", "")}"',
            f'gate = "{f.get("gate", "unit")}"',
            f'classe = "{f.get("classe", "@security")}"',
            'protege = "SEC-À-NOMMER"',
            'fichier = "À INSTANCIER"',
            'avant = "À INSTANCIER"',
            'apres = "À INSTANCIER"',
            "",
        ]
    if sans_famille:
        blocs.append("# Sans famille connue (à écrire dans tools/cwe/donnees/familles.toml) : " + ", ".join(sans_famille))
    return "\n".join(blocs) + "\n"


def _liste(v: list[str]) -> str:
    return "[" + ", ".join(f'"{x}"' for x in v) + "]"


def verifier_familles(familles: list[dict], applicables: set[str]) -> list[str]:
    """Chaque famille cite au moins une CWE applicable, une faute en une phrase, une forme."""
    erreurs, vus = [], set()
    for f in familles:
        fid = f.get("id", "?")
        if fid in vus:
            erreurs.append(f"{fid} : identifiant en double")
        vus.add(fid)
        if not f.get("cwe") or not all(FORME_CWE.match(x) for x in f["cwe"]):
            erreurs.append(f"{fid} : `cwe` doit lister des CWE-<n>")
        elif not set(f["cwe"]) & applicables:
            erreurs.append(f"{fid} : aucune de ses CWE n'est applicable")
        if not all(FORME_CAPEC.match(x) for x in f.get("capec", [])):
            erreurs.append(f"{fid} : `capec` doit lister des CAPEC-<n>")
        faute = f.get("faute", "")
        if not faute or faute.count(".") > 1:
            erreurs.append(f"{fid} : `faute` tient en une phrase")
        if not f.get("forme"):
            erreurs.append(f"{fid} : `forme` absente")
    return erreurs
