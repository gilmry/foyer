"""Règle P1 du gate `verify` : un projet DÉRIVÉ du kit ne garde aucune variable du kit d'exemple
(`TODO_*`) dans ce qu'il exécute ou livre ; il les renomme à son préfixe (phase B du pilote).
Bibliothèque standard seulement.

Activation : la règle ne vaut que pour un projet dérivé, reconnu à son REGISTRE d'état Foyer
(`PROJET.md`, `RETROFIT.md` ou `RELEASE.md` à la racine, copié de `pilote/state.template.md`) dont
l'origine est renseignée (`kit-origine: kit-<nom> @ <commit>` dans l'en-tête machine, ou la ligne
« Kit d'origine »). Le kit lui-même n'a pas de registre : la règle y est inopérante, et ses
variables `TODO_*` restent les siennes. Elle s'arme d'elle-même quand la phase B, geste 1, écrit
l'origine au registre du projet.

Portée : le code, les harnais, les tests, le déploiement, les images et l'atelier. Hors portée : la
documentation du kit (AGENTS.md, EVOLUTIONS.md, docs/), qui raconte d'où vient le projet, et les
fichiers du socle (`socle.txt`), qui appartiennent au kit et ne lisent aucune de ces variables."""
from __future__ import annotations

import re
from pathlib import Path

ANCIEN = "TO" + "DO_"  # en deux morceaux : ce fichier ne se signale pas lui-même
MOTIF = re.compile(r"\b" + ANCIEN + r"[A-Z][A-Z0-9_]*")
PORTEE = ("app", "src", "bin", "harness", "tests", "deploiement", "docker", "atelier", "database", "public",
          "frontend", "frontend-todos", "wsgi.py", "requirements.txt", "requirements-dev.txt",
          "requirements-agents.txt", "composer.json")
EXCLUS = {"node_modules", ".astro", "__pycache__", "rapports", ".outils", "vitrine", "goldens", "test-results", "dist"}
REGISTRES = ("PROJET.md", "RETROFIT.md", "RELEASE.md")
_ORIGINE = re.compile(r"^\s*(?:kit-origine:|-\s*\*\*Kit d'origine\*\*\s*:)\s*(kit-[a-z0-9-]+\s*@\s*[0-9a-f]{7,40})",
                      re.MULTILINE)


def origine(racine: Path) -> str | None:
    """« kit-<nom> @ <commit> » lu au registre du projet, ou None (le kit lui-même, ou origine non écrite)."""
    for nom in REGISTRES:
        f = Path(racine) / nom
        if f.is_file():
            m = _ORIGINE.search(f.read_text(encoding="utf-8", errors="replace"))
            if m:
                return re.sub(r"\s+", " ", m.group(1))
    return None


def _socle(racine: Path) -> set[str]:
    f = racine / "socle.txt"
    if not f.exists():
        return set()
    return {l.strip() for l in f.read_text(encoding="utf-8").splitlines() if l.strip() and not l.startswith("#")}


def variables_du_kit(racine: Path) -> list[str]:
    """« chemin:ligne VARIABLE » pour chaque variable du kit présente dans la portée, triés."""
    racine = Path(racine)
    socle = _socle(racine)
    trouves: list[str] = []
    for entree in PORTEE:
        base = racine / entree
        fichiers = [base] if base.is_file() else sorted(p for p in base.rglob("*") if p.is_file()) if base.is_dir() else []
        for f in fichiers:
            rel = f.relative_to(racine).as_posix()
            if rel in socle or EXCLUS & set(f.relative_to(racine).parts):
                continue
            try:
                texte = f.read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            for no, ligne in enumerate(texte.splitlines(), 1):
                for m in MOTIF.finditer(ligne):
                    trouves.append(f"{rel}:{no} {m.group(0)}")
    return sorted(trouves)


def regle_p1(racine: Path) -> list[str]:
    """Échecs de P1 : aucun dans le kit lui-même ; dans un projet dérivé, une ligne par lot de restes."""
    if origine(racine) is None:
        return []
    restes = variables_du_kit(racine)
    if not restes:
        return []
    return [f"P1: {len(restes)} variable(s) du kit d'exemple ({ANCIEN}*) restante(s), à renommer au préfixe du "
            "projet : " + " ; ".join(restes[:5])]
