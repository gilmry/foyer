#!/usr/bin/env python3
"""Gate `mutants` : mutants déclarés, tirés d'une exigence écrite (SEC-xxx, SEC-Kxx) ou d'une règle suivie.

Version Rust de `kit-fastapi/harness/mutants.py` : même catalogue, mêmes verdicts, mêmes codes de
sortie ; seul l'exécuteur change (cargo test au lieu de pytest).

Le catalogue (`tests/mutants/catalogue.toml`) est écrit par les gardiens, pas généré en masse.
Chaque mutant casse une règle précise ; le gate l'applique sur une COPIE du dépôt, jamais dans
l'arbre de travail, et rejoue les tests qu'il désigne. Il compare le verdict à la déclaration :

- `attendu = "tué"` (par défaut) : un test doit rougir (cargo test sort en 101 après compilation) ;
- `attendu = "survivant"` avec `story = "AS-xx"` : trou de preuve connu, suivi par une story.

`tests` désigne des FICHIERS : `tests/<nom>.rs` devient `--test <nom>`, un fichier de `src/`
devient `--lib` (ses tests unitaires). `filtre` (facultatif) restreint aux tests dont le nom le
contient. Une sélection de fichiers `.py` (unittest, bibliothèque standard ; ex. la lecture des
migrations de la seconde barrière, ADR-008) est jouée par `python3 -I -B <fichier>` sur la copie,
sans Docker ; on ne mélange pas `.rs` et `.py` dans un même mutant.

Le gate est rouge quand la réalité diffère de la déclaration, dans un sens ou dans l'autre (cliquet,
comme `architecture-ecarts.txt`) : un survivant non déclaré, ou un survivant déclaré qui est
désormais tué (la story est faite : mettre la ligne à jour). Il est aussi rouge sur :
- un mutant orphelin (le texte `avant` ne figure pas exactement une fois dans le fichier) ;
- une sélection de tests invalide (non verte sur le code intact, vide, ou qui ne compile pas) ;
- un mutant qui ne compile pas, ou qui casse autre chose que des assertions (délai dépassé) ;
- un catalogue mal formé.

Codes de sortie : 0 vert ; 1 verdict contraire à la déclaration ; 2 orphelin ; 3 sélection ou
mutant invalide ; 4 catalogue mal formé ; 5 Docker absent.
Bibliothèque standard seulement (tomllib, Python 3.11+). Décision : skills/ADR-mutants-declares.md.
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

PROTEGE = re.compile(r"^(SEC-\d{3}|SEC-K\d{2,}|R-[\w.-]+|FR-\d+[\w.-]*|ADR-\d+)$")
IDENT = re.compile(r"^M-[\w.-]+$")
MAX_PAR_EXIGENCE = 5
EXCLUS = {".git", "node_modules", "target", "rapports", ".outils", ".secrets", ".foyer"}


def selection(m: dict) -> list[str]:
    """Arguments de `cargo test` pour les fichiers de test d'un mutant."""
    args: list[str] = []
    for t in m["tests"]:
        if t.startswith("tests/") and t.endswith(".rs") and "/" not in t[len("tests/"):]:
            args += ["--test", t[len("tests/"):-3]]
        elif "--lib" not in args:
            args.append("--lib")
    return args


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
        manque = [c for c in ("id", "protege", "fichier", "avant", "apres", "tests") if c not in m]
        if manque:
            erreurs += [f"{ou} : clé `{c}` absente" for c in manque]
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
            erreurs.append(f"{ou} : `tests` doit être une liste non vide de fichiers de test")
        elif not all((racine / t).is_file() and t.endswith((".rs", ".py")) for t in m["tests"]):
            erreurs.append(f"{ou} : `tests` nomme un fichier .rs ou .py absent du dépôt")
        elif len({Path(t).suffix for t in m["tests"]}) != 1:
            erreurs.append(f"{ou} : `tests` mélange .rs et .py")
        elif m["tests"][0].endswith(".py") and "filtre" in m:
            erreurs.append(f"{ou} : `filtre` ne vaut que pour cargo test")
        if "filtre" in m and not isinstance(m["filtre"], str):
            erreurs.append(f"{ou} : `filtre` est un texte")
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
    sortie = subprocess.run(["git", "-C", str(racine), "diff", "--name-only", "--relative", base, "--"],
                            capture_output=True, text=True, check=True).stdout
    suivis = subprocess.run(["git", "-C", str(racine), "ls-files", "--others", "--exclude-standard"],
                            capture_output=True, text=True, check=True).stdout
    return {l for l in (sortie + suivis).splitlines() if l}


class Cargo:
    """`cargo test` dans l'image, sans réseau, sur la copie montée en lecture seule.

    La compilation va dans un volume à part (`--cible`), jamais dans celui des autres gates : un
    binaire muté ne doit pas leur servir. `--utilisateur` : l'autotest compile en utilisateur du
    poste dans un dossier jetable ; le gate du kit compile en root, comme les autres gates Rust.
    """

    def __init__(self, image: str, cible: str, registre: str | None, utilisateur: bool, delai: int):
        self.image, self.cible, self.registre, self.utilisateur, self.delai = image, cible, registre, utilisateur, delai

    def _docker(self, copie: Path, args: list[str]) -> list[str]:
        cmd = ["docker", "run", "--rm", "--network", "none", "-e", "CARGO_NET_OFFLINE=true",
               "-e", "CARGO_INCREMENTAL=0", "-e", "CARGO_TERM_COLOR=never",
               "-e", f"CARGO_BUILD_JOBS={os.environ.get('KIT_CARGO_JOBS', '4')}",
               "-v", f"{copie}:/app:ro", "-w", "/app"]
        if self.utilisateur:
            cmd += ["-u", f"{os.getuid()}:{os.getgid()}", "-e", "HOME=/tmp", "-e", "CARGO_HOME=/tmp/cargo",
                    "-e", "CARGO_TARGET_DIR=/cible", "-v", f"{self.cible}:/cible"]
        else:
            cmd += ["-e", "CARGO_TARGET_DIR=/cible", "-v", f"{self.cible}:/cible"]
        if self.registre:
            cmd += ["-v", f"{self.registre}:/usr/local/cargo/registry"]
        return cmd + [self.image, "cargo", "test", "--locked", "--quiet", *args]

    def jouer(self, copie: Path, sel: list[str], filtre: str) -> tuple[int, float]:
        """0 vert, 1 un test rougit, 3 ne compile pas, 124 délai dépassé, autre : erreur."""
        debut = time.monotonic()
        try:
            build = subprocess.run(self._docker(copie, ["--no-run", *sel]), capture_output=True, text=True, timeout=self.delai)
            if build.returncode != 0:
                return 3, time.monotonic() - debut
            essai = subprocess.run(self._docker(copie, [*sel, "--", *([filtre] if filtre else [])]),
                                   capture_output=True, text=True, timeout=self.delai)
        except subprocess.TimeoutExpired:
            return 124, time.monotonic() - debut
        code = {0: 0, 101: 1}.get(essai.returncode, essai.returncode)
        if code == 0 and re.search(r"running 0 tests", essai.stdout) and not re.search(r"running [1-9]", essai.stdout):
            code = 4  # sélection vide : aucun test joué
        return code, time.monotonic() - debut


def jouer_python(copie: Path, tests: list[str], delai: int) -> tuple[int, float]:
    """Tests unittest d'une sélection `.py` : 0 vert, 1 un test rougit, 124 délai dépassé, 4 aucun
    test joué, autre : erreur. `-I` : ni l'environnement ni le dossier courant ; `-B` : aucun cache."""
    debut = time.monotonic()
    pire = 0
    for t in tests:
        try:
            essai = subprocess.run([sys.executable, "-I", "-B", str(copie / t)], cwd=copie,
                                   capture_output=True, text=True, timeout=delai)
        except subprocess.TimeoutExpired:
            return 124, time.monotonic() - debut
        if essai.returncode == 0 and not re.search(r"^Ran [1-9]", essai.stderr, re.M):
            return 4, time.monotonic() - debut
        code = {0: 0, 1: 1}.get(essai.returncode, essai.returncode)
        if code not in (0, 1):
            return code, time.monotonic() - debut
        pire = max(pire, code)
    return pire, time.monotonic() - debut


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--racine", default=str(Path(__file__).resolve().parent.parent))
    p.add_argument("--catalogue", default="tests/mutants/catalogue.toml")
    p.add_argument("--image", default=os.environ.get("MUTANTS_IMAGE", "todo-kit-rust:local"))
    p.add_argument("--cible", default="todo_actix_target_mutants", help="volume (ou dossier absolu) de compilation")
    p.add_argument("--registre", default="todo_actix_cargo", help="volume du registre cargo ; vide : aucun")
    p.add_argument("--utilisateur", action="store_true", help="compiler en utilisateur du poste (autotest)")
    p.add_argument("--base", help="ne jouer que les mutants dont le fichier a changé depuis ce commit")
    p.add_argument("--delai", type=int, default=900, help="secondes par compilation ou exécution de tests")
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

    cargo = Cargo(a.image, a.cible, a.registre or None, a.utilisateur, a.delai)

    def jouer(m: dict) -> tuple[int, float]:
        if m["tests"][0].endswith(".py"):
            return jouer_python(copie, m["tests"], a.delai)
        return cargo.jouer(copie, selection(m), m.get("filtre", ""))
    resultats: list[dict] = []
    pire = 0
    debut = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="mutants-") as tmp:
        copie = Path(tmp) / "depot"
        # copy (pas copy2) : des dates neuves, sinon cargo, qui juge sur la date, reprendrait un
        # binaire compilé d'un mutant au passage précédent dans le même volume de compilation.
        shutil.copytree(racine, copie, ignore=lambda d, noms: [n for n in noms if n in EXCLUS], symlinks=True,
                        copy_function=shutil.copy)
        os.chmod(copie, 0o755)
        # 1. chaque sélection doit être verte sur le code intact
        base_ok: dict[tuple, int] = {}
        for m in mutants:
            cle = (tuple(m["tests"]), m.get("filtre", ""))
            if cle not in base_ok:
                base_ok[cle], _ = jouer(m)
        # 2. chaque mutant, appliqué puis rétabli
        for m in mutants:
            r = {"id": m["id"], "protege": m["protege"], "fichier": m["fichier"], "cwe": m.get("cwe", []),
                 "attendu": m.get("attendu", "tué"), "story": m.get("story", "")}
            cible = copie / m["fichier"]
            texte = cible.read_text(encoding="utf-8")
            n = texte.count(m["avant"])
            cle = (tuple(m["tests"]), m.get("filtre", ""))
            if n != 1:
                r.update(verdict="orphelin", detail=f"`avant` trouvé {n} fois")
                pire = max(pire, 2)
            elif base_ok[cle] != 0:
                r.update(verdict="invalide", detail=f"sélection non verte sur le code intact (code {base_ok[cle]})")
                pire = max(pire, 3)
            else:
                cible.write_text(texte.replace(m["avant"], m["apres"], 1), encoding="utf-8")
                try:
                    code, duree = jouer(m)
                finally:
                    cible.write_text(texte, encoding="utf-8")
                r["duree_s"] = round(duree, 1)
                if code == 1:
                    r["verdict"] = "tué"
                elif code == 0:
                    r["verdict"] = "survivant"
                else:
                    raison = {3: "le mutant ne compile pas", 124: "délai dépassé"}.get(code, f"cargo test sort en {code}")
                    r.update(verdict="invalide", detail=raison)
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
          f"({sum(1 for r in resultats if r['verdict'] == 'survivant' and r['attendu'] == 'survivant')} déclarés), "
          f"{round(time.monotonic() - debut)} s")
    for r in resultats:
        if r.get("ecart") or r["verdict"] in ("orphelin", "invalide"):
            print(f"  🔴 {r['id']} ({r['protege']}, {r['fichier']}) : {r.get('ecart') or r.get('detail')}")
    print("mutants : " + ("🟢" if pire == 0 else "🔴") + f" rapport : {a.rapport}/rapport.md")
    return pire


if __name__ == "__main__":
    sys.exit(main())
