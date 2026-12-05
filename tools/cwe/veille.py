#!/usr/bin/env python3
"""Veille CWE-CAPEC de Foyer : catalogues MITRE → index applicable → couverture des mutants déclarés.

Usage (Python 3.11+, bibliothèque standard seule, lancer avec -I) :
  python3 -I tools/cwe/veille.py sync [--hors-ligne]   met à jour le cache, le journal et l'index
  python3 -I tools/cwe/veille.py index                 refait l'index depuis le cache (hors ligne)
  python3 -I tools/cwe/veille.py verifier              contrôle applicables.toml et familles.toml
  python3 -I tools/cwe/veille.py statut <projet> [--kit fastapi|actix|php] [--rapport <mutants.json>]
  python3 -I tools/cwe/veille.py proposer <projet> [--kit …] [--sortie tests/mutants/candidats.toml]

Codes de sortie : 0 vert ; 1 écart (statut : mutant mal tracé ; verifier : donnée fausse) ;
2 source injoignable sans cache ; 3 entrée absente. Rien n'est écrit dans un projet, sauf le
fichier de candidats que `proposer --sortie` demande explicitement.
Décision : skills/ADR-veille-cwe.md. Mode d'emploi : tools/cwe/README.md.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import sys
import tomllib
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI))

from noyau import domaine, sources  # noqa: E402

DONNEES = ICI / "donnees"
KITS = ("fastapi", "actix", "php")
NOTICE = ("CWE™ et CAPEC™ sont des marques de The MITRE Corporation. Extrait des catalogues CWE et CAPEC, "
          "© The MITRE Corporation, reproduit selon leurs conditions d'utilisation "
          "(https://cwe.mitre.org/about/termsofuse.html, https://capec.mitre.org/about/termsofuse.html).")


def applicables(kit: str | None = None) -> dict[str, dict]:
    d = tomllib.loads((DONNEES / "applicables.toml").read_text(encoding="utf-8"))
    return {a["cwe"]: {"kits": a.get("kits", list(KITS)), "raison": a.get("raison", "")}
            for a in d.get("applicable", []) if kit is None or kit in a.get("kits", KITS)}


def exclues() -> dict[str, str]:
    d = tomllib.loads((DONNEES / "applicables.toml").read_text(encoding="utf-8"))
    return {e["cwe"]: e.get("raison", "") for e in d.get("exclue", [])}


def familles() -> list[dict]:
    return tomllib.loads((DONNEES / "familles.toml").read_text(encoding="utf-8")).get("famille", [])


def index_versionne() -> dict:
    f = DONNEES / "index.json"
    return json.loads(f.read_text(encoding="utf-8")) if f.exists() else {}


def ecrire_index(cache: sources.Cache) -> int:
    v_cwe, v_capec = cache.courante("cwe"), cache.courante("capec")
    brut = cache.lire("cwe", v_cwe) if v_cwe else None
    if brut is None:
        print("veille : 🔴 aucun catalogue CWE en cache ; lancer `sync` une fois en ligne")
        return 2
    xml = cache.lire("capec", v_capec) if v_capec else None
    noms = sources.noms_capec(xml) if xml else {}
    idx = domaine.indexer(v_cwe, sources.faiblesses(brut), noms, applicables())
    idx["version_capec"] = v_capec or "absente du cache"
    idx["exclues"] = exclues()
    idx["notice"] = NOTICE
    (DONNEES / "index.json").write_text(json.dumps(idx, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    n = len(idx["faiblesses"])
    print(f"veille : index CWE {v_cwe} / CAPEC {idx['version_capec']} : {n} faiblesses applicables"
          + (f" ; absentes du catalogue : {', '.join(idx['absentes_du_catalogue'])}" if idx["absentes_du_catalogue"] else "")
          + (f" ; 🔴 dépréciées, à remplacer dans applicables.toml : {', '.join(idx['depreciees'])}" if idx["depreciees"] else ""))
    return 1 if idx["absentes_du_catalogue"] or idx["depreciees"] else 0


def sync(cache: sources.Cache, hors_ligne: bool, cat_cwe=None, cat_capec=None, aujourd_hui: str | None = None) -> int:
    """Interroge la version ; ne télécharge que si elle diffère du cache. Hors ligne : index seul."""
    if hors_ligne:
        return ecrire_index(cache)
    cat_cwe, cat_capec = cat_cwe or sources.CatalogueCWE(), cat_capec or sources.CatalogueCAPEC()
    date = aujourd_hui or dt.date.today().isoformat()
    try:
        ancienne, nouvelle = cache.courante("cwe"), cat_cwe.version()
        if nouvelle != ancienne:
            brut = cat_cwe.contenu()
            avant = sources.faiblesses(cache.lire("cwe", ancienne)) if ancienne and cache.lire("cwe", ancienne) else []
            ecart = domaine.comparer(ancienne, avant, nouvelle, sources.faiblesses(brut))
            cache.ecrire("cwe", nouvelle, "json", brut)
            journal = DONNEES / "journal-cwe.md"
            tete = journal.read_text(encoding="utf-8") if journal.exists() else (
                "# Journal des versions du catalogue CWE\n\n*Écrit par `tools/cwe/veille.py sync`. "
                "⚑ : faiblesse applicable à un kit (applicables.toml).*\n\n")
            journal.write_text(tete + domaine.journaliser(ecart, date, set(applicables())) + "\n", encoding="utf-8")
            print(f"veille : CWE {ancienne or '(aucune)'} → {nouvelle} ; "
                  f"{len(ecart.ajoutees)} ajoutées, {len(ecart.retirees)} retirées, {len(ecart.modifiees)} modifiées")
        else:
            print(f"veille : CWE {nouvelle} déjà en cache")
        v_capec = cat_capec.version()
        if v_capec != cache.courante("capec"):
            cache.ecrire("capec", v_capec, "xml", cat_capec.contenu())
            print(f"veille : CAPEC {v_capec} mis en cache")
    except OSError as e:
        print(f"veille : source injoignable ({e}) ; index refait depuis le cache")
        return ecrire_index(cache) or (0 if cache.courante("cwe") else 2)
    return ecrire_index(cache)


def lire_projet(projet: Path, rapport: str | None) -> tuple[list[dict], dict[str, str], str]:
    cat = projet / "tests/mutants/catalogue.toml"
    if not cat.exists():
        raise FileNotFoundError(f"{cat} absent")
    mutants = tomllib.loads(cat.read_text(encoding="utf-8")).get("mutant", [])
    chemins = [Path(rapport)] if rapport else [projet / "rapports/mutants/mutants.json",
                                                 projet / "harness/rapports/mutants/mutants.json"]
    for c in chemins:
        c = c if c.is_absolute() else projet / c if rapport else c
        if c.exists():
            return mutants, domaine.verdicts(json.loads(c.read_text(encoding="utf-8"))), str(c)
    return mutants, {}, "aucun rapport du gate mutants (verdicts : non joués)"


def statut(projet: Path, kit: str, rapport: str | None) -> int:
    try:
        mutants, verdicts, source = lire_projet(projet, rapport)
    except FileNotFoundError as e:
        print(f"statut : 🔴 {e}")
        return 3
    app = set(applicables(kit))
    connues = set(index_versionne().get("faiblesses", {})) | set(exclues())
    idx = index_versionne()
    c = domaine.couvrir(mutants, verdicts, app, connues if idx else set(), set(idx.get("depreciees", [])))
    print(f"Couverture CWE du projet {projet.name} (kit {kit}) — rapport : {source}\n")
    print("| Exigence | Mutants | Tués | Survivants | Non joués | CWE tracées |\n|---|---|---|---|---|---|")
    for e, v in sorted(c.par_exigence.items()):
        print(f"| {e} | {v['mutants']} | {v['tués']} | {v['survivants']} | {v['non_joués']} | {', '.join(v['cwe']) or '—'} |")
    print(f"\nCWE applicables couvertes par un mutant tué : {len(c.cwe_couvertes)}/{len(app)} ({c.taux(len(app)):.0%})")
    print("CWE orphelines (applicables, aucun mutant tué) : " + (", ".join(c.orphelines) or "aucune"))
    if c.sans_trace:
        print(f"Mutants sans `cwe` ({len(c.sans_trace)}) : " + ", ".join(c.sans_trace))
    for e in c.erreurs:
        print(f"  🔴 {e}")
    return 1 if c.erreurs else 0


def proposer(projet: Path, kit: str, rapport: str | None, sortie: str | None) -> int:
    try:
        mutants, verdicts, _ = lire_projet(projet, rapport)
    except FileNotFoundError as e:
        print(f"proposer : 🔴 {e}")
        return 3
    c = domaine.couvrir(mutants, verdicts, set(applicables(kit)), set())
    texte = domaine.proposer(c.orphelines, familles(), index_versionne(), kit)
    if sortie:
        (projet / sortie).write_text(texte, encoding="utf-8")
        print(f"proposer : {texte.count('[[candidat]]')} candidats écrits dans {projet / sortie}")
    else:
        sys.stdout.write(texte)
    return 0


def verifier() -> int:
    app, exc = set(applicables()), set(exclues())
    erreurs = domaine.verifier_familles(familles(), app)
    for k in sorted(app & exc):
        erreurs.append(f"{k} : à la fois applicable et exclue")
    for k in app | exc:
        if not domaine.FORME_CWE.match(k):
            erreurs.append(f"{k} : forme CWE-<n> attendue")
    sans = sorted(app - {x for f in familles() for x in f["cwe"]}, key=lambda k: int(k.split("-")[1]))
    for e in erreurs:
        print(f"  🔴 {e}")
    print(f"verifier : {len(app)} applicables, {len(exc)} exclues, {len(familles())} familles"
          + (f" ; sans famille : {', '.join(sans)}" if sans else "") + (" 🔴" if erreurs else " 🟢"))
    return 1 if erreurs else 0


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    s = p.add_subparsers(dest="cmd", required=True)
    a = s.add_parser("sync"); a.add_argument("--hors-ligne", action="store_true")
    s.add_parser("index"); s.add_parser("verifier")
    for nom in ("statut", "proposer"):
        a = s.add_parser(nom)
        a.add_argument("projet", type=Path)
        a.add_argument("--kit", choices=KITS, default="fastapi")
        a.add_argument("--rapport", help="mutants.json du gate (défaut : rapports/mutants/ ou harness/rapports/mutants/)")
        if nom == "proposer":
            a.add_argument("--sortie", help="chemin relatif au projet (ex. tests/mutants/candidats.toml)")
    a = p.parse_args(argv)
    if a.cmd == "sync":
        return sync(sources.Cache(), a.hors_ligne)
    if a.cmd == "index":
        return ecrire_index(sources.Cache())
    if a.cmd == "verifier":
        return verifier()
    if a.cmd == "statut":
        return statut(a.projet.resolve(), a.kit, a.rapport)
    return proposer(a.projet.resolve(), a.kit, a.rapport, a.sortie)


if __name__ == "__main__":
    sys.exit(main())
