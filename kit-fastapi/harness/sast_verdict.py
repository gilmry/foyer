"""Verdict du gate `sast` : bibliothèque standard seule, joué sur le poste par `harness/run-sast.sh`.

Échec fermé : le gate ne rend vert que ce qu'il a réellement mesuré. Deux jugements, sur le SARIF
(constats, règles réellement chargées, notifications) et le JSON (`paths.scanned`) d'Opengrep :

- `produit` : rouge si une règle déclarée dans `harness/sast/*.yml` n'est pas chargée, ou si une
  règle chargée n'y est pas déclarée (liste fermée) ; si Opengrep a signalé une erreur ou un
  avertissement, ou rendu un code non nul ; si un fichier analysable du produit n'a pas été analysé
  (exclusions par défaut, taille, fichier minifié, `.semgrepignore`) ; si un fichier a une extension
  que le gate ne connaît pas ; si un constat n'est pas accepté au tri, ou si le tri est mal formé,
  périmé (nombre accepté > constaté), sans raison dans `TRIAGE.md`, ou s'il vise une règle SANS
  EXCEPTION (`sans_exception: true` dans les métadonnées de la règle).
- `temoins` : rouge si une règle n'a pas de témoin ou pas de ligne `SAST-ROUGE`, si un témoin n'a pas
  de règle, si une ligne marquée n'est pas signalée par SA règle, si une ligne muette l'est.

La liste des règles attendues est lue dans le TEXTE des fichiers de règles, indépendamment
d'Opengrep : une règle qu'Opengrep écarterait (schéma cassé) manque au chargement et rougit.

    python3 -I harness/sast_verdict.py produit RAPPORTS RACINE REGLES ACCEPTES TRIAGE CODE DOSSIER...
    python3 -I harness/sast_verdict.py temoins RAPPORTS TEMOINS REGLES
"""
from __future__ import annotations

import collections
import json
import os
import re
import sys
from pathlib import Path

ANALYSEES = frozenset({".py", ".php", ".rs", ".ts", ".mts", ".cts", ".tsx", ".js", ".mjs", ".cjs", ".jsx", ".svelte", ".astro",
                       ".md", ".mdx", ".html", ".htm"})
INERTES = frozenset({".css", ".gitkeep", ".json", ".svg", ".png", ".jpg", ".jpeg", ".webp", ".gif", ".ico",
                     ".woff", ".woff2", ".txt", ".pyc", ".typed"})
IGNORES = frozenset({".semgrepignore", ".opengrepignore"})

_ID = re.compile(r"^\s*-\s+id:\s*[\"']?([A-Za-z0-9_.-]+)", re.MULTILINE)
_SANS_EXCEPTION = re.compile(r"\bsans_exception:\s*true\b")


def regles_declarees(dossier: Path) -> tuple[frozenset[str], frozenset[str]]:
    """(règles déclarées, règles sans exception) lues dans le texte de `<dossier>/*.yml`."""
    toutes, sans = set(), set()
    for f in sorted(Path(dossier).glob("*.yml")):
        texte = f.read_text(encoding="utf-8")
        debuts = list(_ID.finditer(texte))
        for i, m in enumerate(debuts):
            bloc = texte[m.end():debuts[i + 1].start() if i + 1 < len(debuts) else len(texte)]
            toutes.add(m.group(1))
            if _SANS_EXCEPTION.search(bloc):
                sans.add(m.group(1))
    return frozenset(toutes), frozenset(sans)


def _relatif(uri: str) -> str:
    if uri.startswith("file://"):
        uri = uri[len("file://"):]
    if uri.startswith("/src/"):
        uri = uri[len("/src/"):]
    while uri.startswith("./"):
        uri = uri[2:]
    return uri.lstrip("/")


def _court(ident: str) -> str:
    return ident.rsplit(".", 1)[-1]


def constats(sarif: dict) -> list[tuple[str, str, int]]:
    trouves = []
    for run in sarif.get("runs", []):
        for r in run.get("results", []):
            lieu = r["locations"][0]["physicalLocation"]
            trouves.append((_court(r.get("ruleId", "?")), _relatif(lieu["artifactLocation"]["uri"]),
                            int(lieu.get("region", {}).get("startLine", 0))))
    return trouves


def regles_chargees(sarif: dict) -> set[str]:
    return {_court(r["id"]) for run in sarif.get("runs", []) for r in run.get("tool", {}).get("driver", {}).get("rules", [])}


def problemes_d_execution(sarif: dict) -> list[str]:
    runs = sarif.get("runs", [])
    if not runs:
        return ["aucun passage d'Opengrep dans le rapport"]
    erreurs = []
    for run in runs:
        for inv in run.get("invocations", []):
            if inv.get("executionSuccessful") is False:
                erreurs.append("passage d'Opengrep en échec (executionSuccessful: false)")
            for n in inv.get("toolExecutionNotifications", []):
                if n.get("level", "error") in ("error", "warning"):
                    texte = n.get("message", {}).get("text", "").splitlines()
                    erreurs.append("Opengrep signale « %s » : %s" % (n.get("descriptor", {}).get("id", "?"),
                                                                       texte[0] if texte else ""))
    return erreurs


def _liste_fermee(sarif: dict, attendues) -> list[str]:
    chargees = regles_chargees(sarif)
    erreurs = ["règle attendue non chargée : %s" % r for r in sorted(set(attendues) - chargees)]
    erreurs += ["règle chargée hors de la liste fermée : %s" % r for r in sorted(chargees - set(attendues))]
    return erreurs


def lire_acceptes(texte: str, attendues, sans_exception=frozenset()) -> tuple[dict, list[str]]:
    acceptes, erreurs = {}, []
    for no, brute in enumerate(texte.splitlines(), 1):
        champs = brute.split("#", 1)[0].split()
        if not champs:
            continue
        if len(champs) != 3:
            erreurs.append("acceptes.txt:%d : ligne mal formée (règle fichier nombre) : %s" % (no, brute.strip()))
            continue
        regle, fichier, nombre = champs
        if not nombre.isdigit() or int(nombre) < 1:
            erreurs.append("acceptes.txt:%d : nombre invalide (entier ≥ 1) : %s" % (no, nombre))
            continue
        if any(c in fichier for c in "*?[]") or fichier.endswith("/"):
            erreurs.append("acceptes.txt:%d : motif ou dossier refusé, un fichier exact : %s" % (no, fichier))
            continue
        if regle in sans_exception:
            erreurs.append("acceptes.txt:%d : %s est sans exception, aucune ligne au tri" % (no, regle))
            continue
        if regle not in attendues:
            erreurs.append("acceptes.txt:%d : règle inconnue %s" % (no, regle))
            continue
        if (regle, fichier) in acceptes:
            erreurs.append("acceptes.txt:%d : ligne en double %s %s" % (no, regle, fichier))
            continue
        acceptes[(regle, fichier)] = int(nombre)
    return acceptes, erreurs


def inventaire(racine: Path, dossiers) -> tuple[set[str], list[str]]:
    """Fichiers analysables des dossiers du produit ; erreurs : dossier absent ou vide, extension
    inconnue, fichier d'exclusion d'Opengrep."""
    fichiers, erreurs = set(), []
    for dossier in dossiers:
        base = Path(racine) / dossier
        if not base.is_dir():
            erreurs.append("dossier du produit absent : %s" % dossier)
            continue
        trouves = 0
        for d, sous, noms in os.walk(base):
            sous[:] = [s for s in sous if s != "__pycache__"]
            for nom in noms:
                rel = (Path(d) / nom).relative_to(racine).as_posix()
                trouves += 1
                if nom in IGNORES:
                    erreurs.append("fichier d'exclusion refusé (exception locale) : %s" % rel)
                    continue
                suffixe = Path(nom).suffix.lower() or (nom.lower() if nom.startswith(".") else "")
                if suffixe in ANALYSEES:
                    fichiers.add(rel)
                elif suffixe not in INERTES:
                    erreurs.append("extension inconnue du gate (ni analysée, ni inerte) : %s" % rel)
        if not trouves:
            erreurs.append("dossier du produit vide : %s" % dossier)
    return fichiers, erreurs


def juger_produit(sarif: dict, acceptes: str, triage: str | None, attendues, sans_exception=frozenset(),
                  code: int = 0, analyses: set[str] | None = None, inventaire_reel: set[str] | None = None) -> list[str]:
    erreurs = problemes_d_execution(sarif)
    if code != 0:
        erreurs.append("Opengrep a rendu le code %d" % code)
    erreurs += _liste_fermee(sarif, attendues)
    if inventaire_reel is not None:
        vus = {_relatif(p) for p in (analyses or set())}
        erreurs += ["fichier du produit non analysé : %s" % f for f in sorted(inventaire_reel - vus)]
    vus = collections.Counter((r, f) for r, f, _ in constats(sarif))
    tri, erreurs_tri = lire_acceptes(acceptes, attendues, sans_exception)
    erreurs += erreurs_tri
    for (regle, fichier), n in sorted(vus.items()):
        if regle in sans_exception:
            erreurs.append("%s %s : %d constat(s), règle sans exception" % (regle, fichier, n))
        elif n > tri.get((regle, fichier), 0):
            erreurs.append("%s %s : %d constat(s), %d accepté(s)" % (regle, fichier, n, tri.get((regle, fichier), 0)))
    for (regle, fichier), n in sorted(tri.items()):
        if vus.get((regle, fichier), 0) < n:
            erreurs.append("acceptes.txt : %s %s accepte %d constat(s), %d constaté(s) : tri périmé"
                           % (regle, fichier, n, vus.get((regle, fichier), 0)))
        if triage is not None and not any(regle in l and fichier in l for l in triage.splitlines()):
            erreurs.append("acceptes.txt : %s %s sans raison dans TRIAGE.md" % (regle, fichier))
    return erreurs


def marques(racine: Path) -> dict[str, set[tuple[str, int]]]:
    trouvees: dict[str, set[tuple[str, int]]] = {}
    for dossier in sorted(p for p in Path(racine).iterdir() if p.is_dir()):
        lignes = set()
        for f in sorted(p for p in dossier.rglob("*") if p.is_file()):
            rel = f.relative_to(dossier).as_posix()
            for no, ligne in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
                if "SAST-ROUGE-SUIVANTE" in ligne:
                    lignes.add((rel, no + 1))
                elif "SAST-ROUGE" in ligne:
                    lignes.add((rel, no))
        trouvees[dossier.name] = lignes
    return trouvees


def juger_temoins(sarif: dict, marques_: dict[str, set[tuple[str, int]]], attendues) -> list[str]:
    erreurs = problemes_d_execution(sarif) + _liste_fermee(sarif, attendues)
    chargees = regles_chargees(sarif)
    for regle in sorted(chargees - set(marques_)):
        erreurs.append("règle sans témoin : %s (harness/sast/temoins/%s/)" % (regle, regle))
    for regle in sorted(set(marques_) - chargees):
        erreurs.append("témoin sans règle chargée : %s" % regle)
    vus = collections.defaultdict(set)
    for regle, chemin, ligne in constats(sarif):
        dossier, _, fichier = chemin.partition("/")
        if dossier == regle:
            vus[regle].add((fichier, ligne))
    for regle in sorted(set(marques_) & chargees):
        attendu = marques_[regle]
        if not attendu:
            erreurs.append("règle sans ligne SAST-ROUGE dans son témoin : %s" % regle)
        for fichier, ligne in sorted(attendu - vus[regle]):
            erreurs.append("%s : témoin non signalé %s:%d" % (regle, fichier, ligne))
        for fichier, ligne in sorted(vus[regle] - attendu):
            erreurs.append("%s : ligne muette signalée %s:%d" % (regle, fichier, ligne))
    return erreurs


# ---------------------------------------------------------------- ligne de commande

def _charger(chemin: Path) -> dict:
    try:
        return json.loads(Path(chemin).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def _produit(rapports: Path, racine: Path, regles: Path, acceptes: Path, triage: Path, code: int,
             dossiers: list[str]) -> list[str]:
    attendues, sans_exception = regles_declarees(regles)
    sarif = _charger(rapports / "opengrep.sarif")
    print("  %d règle(s) déclarée(s), %d constat(s)" % (len(attendues), len(constats(sarif))))
    analyses = set(_charger(rapports / "opengrep.json").get("paths", {}).get("scanned", []))
    reel, erreurs = inventaire(racine, dossiers)
    return erreurs + juger_produit(sarif, acceptes.read_text(encoding="utf-8"), triage.read_text(encoding="utf-8"),
                                   attendues, sans_exception, code=code, analyses=analyses, inventaire_reel=reel)


def _temoins(rapports: Path, temoins: Path, regles: Path) -> list[str]:
    """Un passage par dossier de règle (le dossier est la racine analysée : les chemins des témoins
    sont ceux du produit) ; les SARIF sont réunis, chemins préfixés du nom du dossier."""
    attendues, _ = regles_declarees(regles)
    marques_ = marques(temoins)
    reuni = {"runs": []}
    erreurs = []
    for regle in sorted(marques_):
        sarif = _charger(rapports / (regle + ".sarif"))
        code = (rapports / (regle + ".code")).read_text().strip() if (rapports / (regle + ".code")).is_file() else "?"
        if code != "0":
            erreurs.append("%s : Opengrep a rendu le code %s" % (regle, code))
        if not sarif.get("runs"):
            erreurs.append("%s : aucun rapport" % regle)
            continue
        attendus, _ = inventaire(temoins / regle, dossiers=[p.name for p in (temoins / regle).iterdir() if p.is_dir()])
        analyses = {_relatif(p) for p in _charger(rapports / (regle + ".json")).get("paths", {}).get("scanned", [])}
        erreurs += ["%s : témoin non analysé %s" % (regle, f) for f in sorted(attendus - analyses)]
        for run in sarif["runs"]:
            for r in run.get("results", []):
                art = r["locations"][0]["physicalLocation"]["artifactLocation"]
                art["uri"] = regle + "/" + _relatif(art["uri"])
            reuni["runs"].append(run)
    # Chaque passage charge toutes les règles : la liste fermée se juge sur chacun.
    for run in reuni["runs"]:
        erreurs += [e for e in _liste_fermee({"runs": [run]}, attendues) if e not in erreurs]
    return erreurs + juger_temoins(reuni, marques_, attendues)


def main(argv: list[str]) -> int:
    if len(argv) >= 8 and argv[0] == "produit":
        erreurs = _produit(Path(argv[1]), Path(argv[2]), Path(argv[3]), Path(argv[4]), Path(argv[5]), int(argv[6]),
                           argv[7:])
        nom = "sast"
    elif len(argv) == 4 and argv[0] == "temoins":
        erreurs = _temoins(Path(argv[1]), Path(argv[2]), Path(argv[3]))
        nom = "sast (témoins)"
    else:
        print("sast : 🔴 usage : sast_verdict.py produit RAPPORTS RACINE REGLES ACCEPTES TRIAGE CODE DOSSIER... "
              "| temoins RAPPORTS TEMOINS REGLES")
        return 2
    erreurs = list(dict.fromkeys(erreurs))
    for e in erreurs:
        print("  ✗ " + e)
    if erreurs:
        print("%s : 🔴 %d écart(s) — harness/rapports/%s/" % (nom, len(erreurs), "sast" if nom == "sast" else "sast-temoins"))
        return 1
    print("%s : 🟢 — harness/rapports/%s/" % (nom, "sast" if nom == "sast" else "sast-temoins"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
