#!/usr/bin/env python3
"""Gate `mutants` : mutants déclarés, tirés d'une exigence écrite (SEC-xxx) ou d'une règle suivie.

Le catalogue (`tests/mutants/catalogue.toml`) est écrit par les gardiens, pas généré en masse.
Chaque mutant casse une règle précise ; le gate l'applique sur une COPIE du dépôt, jamais dans
l'arbre de travail, et rejoue les tests qu'il désigne. Il compare le verdict à la déclaration :

- `attendu = "tué"` (par défaut) : un test doit rougir (PHPUnit sort en 1) ;
- `attendu = "survivant"` avec `story = "AS-xx"` : trou de preuve connu, suivi par une story.

Le gate est rouge quand la réalité diffère de la déclaration, dans un sens ou dans l'autre (cliquet,
comme `architecture-ecarts.txt`) : un survivant non déclaré, ou un survivant déclaré qui est
désormais tué (la story est faite : mettre la ligne à jour). Il est aussi rouge sur :
- un mutant orphelin (le texte `avant` ne figure pas exactement une fois dans le fichier) ;
- une sélection de tests invalide (non verte sur le code intact, vide, ou en erreur) ;
- un mutant qui casse autre chose que des assertions (PHPUnit sort en 2, ou PHP en erreur fatale,
  255) : un mutant qui ne se charge pas ne prouve rien ;
- un catalogue mal formé.

Codes de sortie : 0 vert ; 1 verdict contraire à la déclaration ; 2 orphelin ; 3 sélection ou
mutant invalide ; 4 catalogue mal formé ; 5 Docker absent.
Bibliothèque standard seulement (tomllib, Python 3.11+). Décision : skills/ADR-mutants-declares.md.
Version PHP de `harness/mutants.py` de kit-fastapi : mêmes catalogue, verdicts, codes de sortie et
rapport ; seul le juge change (le PHPUnit du kit, `harness/.phpunit.phar`, dans l'image du kit).
`protege` admet aussi les exigences du kit, `SEC-Kxx` (docs/modele-de-menaces.md).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path

PROTEGE = re.compile(r"^(SEC-(?:K\d{2,}|\d{3})|R-[\w.-]+|FR-\d+[\w.-]*|ADR-\d+)$")
IDENT = re.compile(r"^M-[\w.-]+$")
MAX_PAR_EXIGENCE = 5
EXCLUS = {".git", "node_modules", "vendor", "var", ".phpunit.cache", "rapports", ".outils"}


def lire_catalogue(chemin: Path, racine: Path) -> tuple[list[dict], list[str]]:
    erreurs: list[str] = []
    if not chemin.exists():
        return [], []
    try:
        donnees = tomllib.loads(chemin.read_text(encoding="utf-8"))
    except tomllib.TOMLDecodeError as e:
        return [], [f"catalogue illisible : {e}"]
    mutants = donnees.get("mutant", [])
    vus: set[str] = set()
    par_exigence: dict[str, int] = {}
    for i, m in enumerate(mutants):
        ou = f"mutant n°{i + 1} ({m.get('id', '?')})"
        for cle in ("id", "protege", "fichier", "avant", "apres", "tests"):
            if cle not in m:
                erreurs.append(f"{ou} : clé `{cle}` absente")
        if erreurs and erreurs[-1].startswith(ou):
            continue
        if not IDENT.match(m["id"]):
            erreurs.append(f"{ou} : identifiant hors forme M-…")
        if m["id"] in vus:
            erreurs.append(f"{ou} : identifiant en double")
        vus.add(m["id"])
        if not PROTEGE.match(m["protege"]):
            erreurs.append(f"{ou} : `protege` doit nommer SEC-xxx, SEC-Kxx, R-…, FR-… ou ADR-…")
        par_exigence[m["protege"]] = par_exigence.get(m["protege"], 0) + 1
        if m["avant"] == m["apres"]:
            erreurs.append(f"{ou} : `avant` et `apres` identiques")
        if not isinstance(m["tests"], list) or not m["tests"] or not all(isinstance(t, str) and t for t in m["tests"]):
            erreurs.append(f"{ou} : `tests` doit être une liste non vide de fichiers de test PHPUnit")
        attendu = m.get("attendu", "tué")
        if attendu not in ("tué", "survivant"):
            erreurs.append(f"{ou} : `attendu` vaut « tué » ou « survivant »")
        if attendu == "survivant" and not re.match(r"^(AS|TE)-\d+$", m.get("story", "")):
            erreurs.append(f"{ou} : un survivant déclaré nomme sa story (`story = \"AS-xx\"`)")
        f = (racine / m["fichier"]).resolve()
        if not str(f).startswith(str(racine.resolve()) + os.sep) or not f.is_file():
            erreurs.append(f"{ou} : fichier introuvable dans le dépôt : {m['fichier']}")
    for exigence, n in sorted(par_exigence.items()):
        if n > MAX_PAR_EXIGENCE:
            erreurs.append(f"{exigence} : {n} mutants, {MAX_PAR_EXIGENCE} au plus (catalogue contrôlé)")
    return mutants, erreurs


def fichiers_changes(racine: Path, base: str) -> set[str]:
    sortie = subprocess.run(["git", "-C", str(racine), "diff", "--name-only", base, "--"],
                            capture_output=True, text=True, check=True).stdout
    suivis = subprocess.run(["git", "-C", str(racine), "ls-files", "--others", "--exclude-standard"],
                            capture_output=True, text=True, check=True).stdout
    return {l for l in (sortie + suivis).splitlines() if l}


def jouer(copie: Path, image: str, tests: list[str], delai: int) -> tuple[int, float]:
    """Joue chaque fichier de la sélection avec le PHPUnit et la configuration du kit.

    Code rendu : 1 si un fichier rougit (assertion ou erreur de test), 0 si tous sont verts,
    sinon le premier code anormal (2 : PHPUnit en échec, 255 : erreur fatale de PHP, 124 : délai).
    PHPUnit ne prend qu'un chemin en argument : un fichier par exécution.
    """
    debut = time.monotonic()
    if not all((copie / t).is_file() for t in tests):
        return 3, 0.0
    codes = []
    for fichier in tests:
        cmd = ["docker", "run", "--rm", "--network", "none", "-u", f"{os.getuid()}:{os.getgid()}",
               "-e", "HOME=/tmp", "-e", "TZ=UTC", "-v", f"{copie}:/app:ro", "-w", "/app", image,
               "php", "harness/.phpunit.phar", "-c", "harness/phpunit.xml", "--do-not-cache-result",
               "--stop-on-defect", "--no-progress", fichier]
        try:
            code = subprocess.run(cmd, capture_output=True, text=True, timeout=delai).returncode
        except subprocess.TimeoutExpired:
            code = 124
        codes.append(code)
        if code == 1:
            break
    if 1 in codes:
        return 1, time.monotonic() - debut
    anormal = [c for c in codes if c != 0]
    return (anormal[0] if anormal else 0), time.monotonic() - debut


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--racine", default=str(Path(__file__).resolve().parent.parent))
    p.add_argument("--catalogue", default="tests/mutants/catalogue.toml")
    p.add_argument("--image", default=os.environ.get("MUTANTS_IMAGE", "todo-kit-php:local"))
    p.add_argument("--base", help="ne jouer que les mutants dont le fichier a changé depuis ce commit")
    p.add_argument("--delai", type=int, default=300, help="secondes par exécution de tests")
    p.add_argument("--rapport", default="harness/rapports/mutants")
    a = p.parse_args()

    racine = Path(a.racine).resolve()
    mutants, erreurs = lire_catalogue(racine / a.catalogue, racine)
    if erreurs:
        print("mutants : 🔴 catalogue mal formé", *erreurs, sep="\n  ")
        return 4
    if a.base:
        changes = fichiers_changes(racine, a.base)
        mutants = [m for m in mutants if m["fichier"] in changes or a.catalogue in changes]
    if not mutants:
        print("mutants : 🟢 aucun mutant à jouer" + (f" (aucun fichier muté n'a changé depuis {a.base})" if a.base else ""))
        return 0
    if shutil.which("docker") is None:
        print("mutants : 🔴 Docker absent")
        return 5

    resultats: list[dict] = []
    pire = 0
    with tempfile.TemporaryDirectory(prefix="mutants-") as tmp:
        copie = Path(tmp) / "depot"
        shutil.copytree(racine, copie, ignore=lambda d, noms: [n for n in noms if n in EXCLUS], symlinks=True)
        os.chmod(copie, 0o755)
        # 1. chaque sélection doit être verte sur le code intact
        selections = {tuple(m["tests"]) for m in mutants}
        base_ok: dict[tuple, int] = {}
        for sel in selections:
            code, _ = jouer(copie, a.image, list(sel), a.delai)
            base_ok[sel] = code
        # 2. chaque mutant, appliqué puis rétabli
        for m in mutants:
            r = {"id": m["id"], "protege": m["protege"], "fichier": m["fichier"],
                 "attendu": m.get("attendu", "tué"), "story": m.get("story", "")}
            cible = copie / m["fichier"]
            texte = cible.read_text(encoding="utf-8")
            n = texte.count(m["avant"])
            sel = tuple(m["tests"])
            if n != 1:
                r.update(verdict="orphelin", detail=f"`avant` trouvé {n} fois")
                pire = max(pire, 2)
            elif base_ok[sel] != 0:
                r.update(verdict="invalide", detail=f"sélection non verte sur le code intact (PHPUnit {base_ok[sel]})")
                pire = max(pire, 3)
            else:
                cible.write_text(texte.replace(m["avant"], m["apres"], 1), encoding="utf-8")
                try:
                    code, duree = jouer(copie, a.image, list(sel), a.delai)
                finally:
                    cible.write_text(texte, encoding="utf-8")
                r["duree_s"] = round(duree, 1)
                if code == 1:
                    r["verdict"] = "tué"
                elif code == 0:
                    r["verdict"] = "survivant"
                else:
                    r.update(verdict="invalide", detail=f"PHPUnit sort en {code} (le mutant casse autre chose qu'une assertion)")
                    pire = max(pire, 3)
                if r["verdict"] in ("tué", "survivant") and r["verdict"] != r["attendu"]:
                    r["ecart"] = ("survivant non déclaré" if r["verdict"] == "survivant"
                                  else f"déclaré survivant ({r['story']}) mais tué : mettre la ligne à jour")
                    pire = max(pire, 1)
            resultats.append(r)

    dossier = racine / a.rapport
    dossier.mkdir(parents=True, exist_ok=True)
    (dossier / "mutants.json").write_text(json.dumps(resultats, ensure_ascii=False, indent=1), encoding="utf-8")
    lignes = ["| Mutant | Protège | Attendu | Verdict | Écart |", "|---|---|---|---|---|"]
    for r in resultats:
        lignes.append(f"| {r['id']} | {r['protege']} | {r['attendu']}{' (' + r['story'] + ')' if r['story'] else ''} "
                      f"| {r['verdict']} | {r.get('ecart') or r.get('detail') or ''} |")
    (dossier / "rapport.md").write_text("\n".join(lignes) + "\n", encoding="utf-8")

    tues = sum(r["verdict"] == "tué" for r in resultats)
    surv = sum(r["verdict"] == "survivant" for r in resultats)
    print(f"mutants : {len(resultats)} joués, {tues} tués, {surv} survivants "
          f"({sum(1 for r in resultats if r['verdict'] == 'survivant' and r['attendu'] == 'survivant')} déclarés)")
    for r in resultats:
        if r.get("ecart") or r["verdict"] in ("orphelin", "invalide"):
            print(f"  🔴 {r['id']} ({r['protege']}, {r['fichier']}) : {r.get('ecart') or r.get('detail')}")
    print("mutants : " + ("🟢" if pire == 0 else "🔴") + f" rapport : {a.rapport}/rapport.md")
    return pire


if __name__ == "__main__":
    sys.exit(main())
