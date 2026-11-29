"""Gate `architecture` : le sens des dépendances entre couches (exit 0 = 🟢, ≠0 = 🔴).

Python standard seulement (ast) : il tourne partout où tourne Python 3, sans les dépendances du
kit, en moins d'une seconde. Complète le H1 de verify.py, qui ne regarde que les bibliothèques
d'infrastructure.

  A1  app/domain/       ne dépend d'aucune autre couche (application, adapter, http) ni des
                        modules d'infrastructure du paquet (db, config, migrate, accounts)
  A2  app/application/  ne dépend ni des adaptateurs, ni de HTTP, ni de ces modules
  A3  app/adapter/      ne dépend pas de HTTP
  A4  app/http/         ne dépend pas des adaptateurs : une route appelle un cas d'usage par un
                        port, la composition (choix des adaptateurs) vit hors de la couche HTTP
  A5  chaque cas d'usage (classe à méthode `execute` sous app/application/) est nommé dans un
      test sous tests/

Cliquet : les écarts qui existaient quand la règle est née sont listés, avec leur motif, dans
harness/architecture-ecarts.txt. Tout écart absent de cette liste rend le gate rouge. Un écart
corrigé se retire de la liste ; on n'y ajoute jamais rien sans décision tracée (ADR du kit).
Limites nommées : un import fait par importlib ou dans une chaîne n'est pas suivi.
"""
from __future__ import annotations

import ast
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ECARTS = ROOT / "harness" / "architecture-ecarts.txt"
INFRA = ("app.db", "app.config", "app.migrate", "app.accounts")
REGLES = {  # code : (couche, préfixes interdits)
    "A1": ("domain", ("app.application", "app.adapter", "app.http", *INFRA)),
    "A2": ("application", ("app.adapter", "app.http", *INFRA)),
    "A3": ("adapter", ("app.http",)),
    "A4": ("http", ("app.adapter",)),
}


def module_de(chemin: Path) -> str:
    parts = list(chemin.relative_to(ROOT).with_suffix("").parts)
    return ".".join(parts[:-1] if parts[-1] == "__init__" else parts)


def imports(chemin: Path) -> set[str]:
    """Les modules du paquet `app` importés par un fichier, imports relatifs résolus."""
    arbre = ast.parse(chemin.read_text(encoding="utf-8"), filename=str(chemin))
    paquet = module_de(chemin) if chemin.name == "__init__.py" else module_de(chemin).rpartition(".")[0]
    sortie: set[str] = set()
    for noeud in ast.walk(arbre):
        if isinstance(noeud, ast.Import):
            sortie.update(a.name for a in noeud.names)
        elif isinstance(noeud, ast.ImportFrom):
            if noeud.level:
                base = paquet.split(".")
                base = base[: len(base) - (noeud.level - 1)] if noeud.level > 1 else base
                racine = ".".join(base + ([noeud.module] if noeud.module else []))
            else:
                racine = noeud.module or ""
            sortie.add(racine)
            # « from app import config » : le nom importé est lui-même un module, s'il en existe un.
            for a in noeud.names:
                chemin_nom = ROOT.joinpath(*f"{racine}.{a.name}".split("."))
                if chemin_nom.with_suffix(".py").is_file() or chemin_nom.is_dir():
                    sortie.add(f"{racine}.{a.name}")
    sortie = {m for m in sortie if m == "app" or m.startswith("app.")}
    # Un paquet dont un module est aussi importé ne compte pas à part (« app.adapter » et
    # « app.adapter.factory » : un seul constat, le plus précis).
    return {m for m in sortie if not any(n.startswith(m + ".") for n in sortie)}


def constats() -> list[str]:
    trouves: list[str] = []
    for code, (couche, interdits) in REGLES.items():
        for f in sorted((ROOT / "app" / couche).rglob("*.py")):
            if "__pycache__" in f.parts:
                continue
            for m in sorted(imports(f)):
                if any(m == i or m.startswith(i + ".") for i in interdits):
                    trouves.append(f"{code} {f.relative_to(ROOT)} {m}")
    # A5 : un cas d'usage par classe à méthode execute ; son nom doit paraître dans un test.
    textes_tests = "\n".join(p.read_text(encoding="utf-8") for p in (ROOT / "tests").rglob("*.py")
                             if "__pycache__" not in p.parts)
    for f in sorted((ROOT / "app" / "application").rglob("*.py")):
        if "__pycache__" in f.parts:
            continue
        for noeud in ast.parse(f.read_text(encoding="utf-8")).body:
            if isinstance(noeud, ast.ClassDef) and any(
                    isinstance(n, ast.FunctionDef) and n.name == "execute" for n in noeud.body):
                if noeud.name not in textes_tests:
                    trouves.append(f"A5 {f.relative_to(ROOT)} {noeud.name} sans test")
    return sorted(set(trouves))


def main() -> int:
    connus: set[str] = set()
    if ECARTS.exists():
        for ligne in ECARTS.read_text(encoding="utf-8").splitlines():
            ligne = ligne.split("#", 1)[0].strip()
            if ligne:
                connus.add(ligne)
    vus = constats()
    nouveaux = [c for c in vus if c not in connus]
    for c in nouveaux:
        print(f"  ✗ {c}")
    for c in sorted(connus - set(vus)):
        print(f"  ↺ écart corrigé, à retirer de {ECARTS.relative_to(ROOT)} : {c}")
    if nouveaux:
        print("architecture: 🔴 dépendance contraire au sens des couches (règles en tête de harness/architecture.py).")
        return 1
    print(f"architecture: 🟢 sens des dépendances respecté ({len(vus)} écart(s) hérité(s), listé(s)).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
