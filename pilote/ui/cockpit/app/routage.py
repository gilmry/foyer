"""Table de routage du cockpit, lue dans le cœur : pilote/signaux.md, règle 2.

Le cockpit ne recopie pas la table, il la lit (ADR-007 de kit-actix, point 5). Chaque ligne donne
un type stable et un rang (deuxième colonne), la porte et la phase, les personas, les skills et le
rôle exécutable. Seuls les liens vers des fichiers du cœur comptent : un persona est un lien vers
personas/ ou bmad/personas/, un skill un lien vers skills/, un rôle un nom de pilote/roles/.

Une ligne de rang « — » ne s'ouvre que par un humain (le PO, ou le parcours) : elle n'est jamais
instanciée par le cockpit. Le texte d'un signal n'entre jamais ici : on route sur le type.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path

NOM = re.compile(r"^[a-z0-9][a-z0-9-]{0,63}$")
_LIEN = re.compile(r"\]\(\.\./([a-z/]+)/([a-z0-9-]+)\.md\)")
_CODE = re.compile(r"`([^`]+)`")


class TableIllisible(ValueError):
    """La table de signaux.md n'a pas la forme attendue : le cockpit refuse de démarrer."""


@dataclass(frozen=True)
class Route:
    type: str
    rang: int | None          # None : ligne ouverte par un humain seulement
    porte: str                # « active » quand la ligne dit « la porte active »
    phase: str
    personas: tuple[str, ...] = field(default_factory=tuple)
    skills: tuple[str, ...] = field(default_factory=tuple)
    role: str | None = None

    @property
    def automatique(self) -> bool:
        return self.rang is not None


def _cellules(ligne: str) -> list[str]:
    return [c.strip() for c in ligne.strip().strip("|").split("|")]


def _porte_phase(cellule: str) -> tuple[str, str]:
    codes = _CODE.findall(cellule)
    porte = codes[0] if codes else "active"
    if "·" in cellule:
        phase = cellule.split("·", 1)[1].strip()
    elif cellule.startswith("phase "):
        phase = cellule[len("phase "):].strip()
    else:   # « la porte active », « la porte active, même phase » : la phase en cours
        phase = "en cours"
    if not re.fullmatch(r"[A-Za-z0-9 ,-]{1,40}", phase):
        raise TableIllisible(f"phase illisible : {cellule!r}")
    if not NOM.match(porte.replace("é", "e")):
        raise TableIllisible(f"porte illisible : {cellule!r}")
    return porte, phase


def lire_table(foyer: Path) -> dict[str, Route]:
    """Lit la table de la règle 2 de pilote/signaux.md dans le dépôt Foyer `foyer`."""
    texte = (foyer / "pilote" / "signaux.md").read_text(encoding="utf-8")
    debut = texte.find("## Règle 2")
    if debut < 0:
        raise TableIllisible("règle 2 introuvable")
    lignes = [l for l in texte[debut:].split("\n## ", 1)[0].splitlines() if l.startswith("|")]
    if len(lignes) < 3:
        raise TableIllisible("table vide")
    entete = _cellules(lignes[0])
    attendu = ["Signal", "Type · rang", "Source déclarée", "Porte · phase", "Persona", "Skill(s)", "Rôle exécutable"]
    if entete != attendu:
        raise TableIllisible(f"en-tête inattendu : {entete}")
    routes: dict[str, Route] = {}
    for ligne in lignes[2:]:
        c = _cellules(ligne)
        if len(c) != len(attendu):
            raise TableIllisible(f"ligne à {len(c)} cellules : {ligne[:60]!r}")
        m = re.fullmatch(r"`([a-z0-9-]+)` · (—|[1-7])", c[1])
        if not m:
            raise TableIllisible(f"type · rang illisible : {c[1]!r}")
        type_, rang = m.group(1), m.group(2)
        porte, phase = _porte_phase(c[3])
        personas = tuple(f"{d}/{n}" for d, n in _LIEN.findall(c[4]) if d in ("personas", "bmad/personas"))
        skills = tuple(n for d, n in _LIEN.findall(c[5]) if d == "skills")
        roles = [r for r in _CODE.findall(c[6]) if NOM.match(r) and (foyer / "pilote" / "roles" / f"{r}.md").is_file()]
        for p in personas:
            if not (foyer / f"{p}.md").is_file():
                raise TableIllisible(f"persona sans fichier : {p}")
        for s in skills:
            if not (foyer / "skills" / f"{s}.md").is_file():
                raise TableIllisible(f"skill sans fichier : {s}")
        if type_ in routes:
            raise TableIllisible(f"type en double : {type_}")
        routes[type_] = Route(type_, None if rang == "—" else int(rang), porte, phase,
                              personas, skills, roles[0] if roles else None)
    return routes
