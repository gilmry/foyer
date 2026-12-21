"""Lecture STATIQUE des migrations pour la seconde barrière du cloisonnement (ADR-008, SEC-K23).

Reprise à l'identique de kit-fastapi (ADR-004 de ce kit, SEC-K39) : seuls cette en-tête et le
numéro de l'ADR cité changent.

Complément sans base du comparateur du gate `integration` (`src/bin/integration.rs`, qui lit le
schéma migré dans le catalogue de PostgreSQL et fait foi) : elle rend jouables par le gate
`mutants`, sans base, les mutants qui retirent `FORCE`, ouvrent la politique ou retirent le
déclencheur `TRUNCATE`. Le gate `verify` (règle R1) la joue sur `database/migrations/pending/`.

Règles, sur les `*.up.sql` lus dans l'ordre :
  - toute table qui porte `owner_id` (créée ou ajoutée), hors `EXCEPTIONS`, a `ENABLE` et
    `FORCE ROW LEVEL SECURITY`, une politique unique et exacte (`POLITIQUE`), et un déclencheur
    `BEFORE TRUNCATE` sur `todo_refuser_truncate()` ;
  - aucune migration ne retire ni ne modifie ensuite la politique, `FORCE` ou le déclencheur ;
  - une clé étrangère vers une table sous politique part d'une table sous politique ;
  - `todo_proprietaire()` lit la variable de transaction telle quelle (corps exact), sans
    `SECURITY DEFINER`.
Lecture par motifs (limite nommée) : la forme des instructions est celle des migrations du kit (une
table créée sur plusieurs lignes, fermée par `\\n);`). Un projet dérivé renomme la colonne, la
variable et les fonctions à son domaine, et tient `EXCEPTIONS` par ADR."""
from __future__ import annotations

import re
import sys
from pathlib import Path

COLONNE = "owner_id"
EXCEPTIONS: frozenset[str] = frozenset()  # tables à propriétaire hors politique : liste fermée, par ADR
POLITIQUE = "USING (owner_id = todo_proprietaire()) WITH CHECK (owner_id = todo_proprietaire())"
FONCTION = "NULLIF(current_setting('todo.owner_id', true), '')"
REFUS_TRUNCATE = "todo_refuser_truncate()"

_I = re.IGNORECASE
_S = re.DOTALL | re.IGNORECASE


def _sans_commentaires(sql: str) -> str:
    return re.sub(r"--[^\n]*", "", sql)


def _espaces(texte: str) -> str:
    return re.sub(r"\s+", " ", texte).strip()


class _Etat:
    def __init__(self) -> None:
        self.tables: set[str] = set()
        self.enable: set[str] = set()
        self.force: set[str] = set()
        self.politiques: dict[str, list[str]] = {}
        self.declencheurs: dict[str, set[str]] = {}  # table → déclencheurs BEFORE TRUNCATE de refus
        self.references: list[tuple[str, str]] = []  # (table qui référence, table référencée)
        self.fonction_vue = False
        self.constats: list[str] = []


def _lire(etat: _Etat, nom: str, texte: str) -> None:
    sql = _sans_commentaires(texte)
    for m in re.finditer(r"CREATE TABLE (?:IF NOT EXISTS )?(\w+)\s*\((.*?)\n\);", sql, _S):
        table, corps = m.group(1).lower(), m.group(2)
        if re.search(rf"^\s*{COLONNE}\s", corps, re.MULTILINE | _I):
            etat.tables.add(table)
        for r in re.finditer(r"\bREFERENCES\s+(\w+)", corps, _I):
            etat.references.append((table, r.group(1).lower()))
    for m in re.finditer(rf"ALTER TABLE (\w+) ADD (?:COLUMN )?{COLONNE}\b", sql, _I):
        etat.tables.add(m.group(1).lower())
    for m in re.finditer(r"ALTER TABLE (\w+) ADD (?:CONSTRAINT \w+ )?(?:FOREIGN KEY\s*\([^)]*\)\s*)?"
                         r"(?:COLUMN )?(?:\w+ [^;]*?)?REFERENCES\s+(\w+)", sql, _I):
        etat.references.append((m.group(1).lower(), m.group(2).lower()))
    for m in re.finditer(r"DROP TABLE (?:IF EXISTS )?(\w+)", sql, _I):
        t = m.group(1).lower()
        for ens in (etat.tables, etat.enable, etat.force):
            ens.discard(t)
        etat.politiques.pop(t, None)
        etat.declencheurs.pop(t, None)
        etat.references = [r for r in etat.references if t not in r]
    etat.enable |= {t.lower() for t in re.findall(r"ALTER TABLE (\w+) ENABLE ROW LEVEL SECURITY", sql, _I)}
    etat.force |= {t.lower() for t in re.findall(r"ALTER TABLE (\w+) FORCE ROW LEVEL SECURITY", sql, _I)}
    for t in re.findall(r"ALTER TABLE (\w+) DISABLE ROW LEVEL SECURITY", sql, _I):
        etat.enable.discard(t.lower())
        etat.constats.append(f"{nom} : RLS désactivée sur {t} (ENABLE retiré)")
    for t in re.findall(r"ALTER TABLE (\w+) NO FORCE ROW LEVEL SECURITY", sql, _I):
        etat.force.discard(t.lower())
        etat.constats.append(f"{nom} : FORCE retiré sur {t}")
    for m in re.finditer(r"CREATE POLICY (\w+) ON (\w+)(.*?);", sql, _S):
        etat.politiques.setdefault(m.group(2).lower(), []).append(_espaces(m.group(3)))
    for m in re.finditer(r"DROP POLICY (?:IF EXISTS )?(\w+) ON (\w+)", sql, _I):
        etat.constats.append(f"{nom} : politique {m.group(1)} retirée de {m.group(2)}")
    for m in re.finditer(r"ALTER POLICY (\w+) ON (\w+)", sql, _I):
        etat.constats.append(f"{nom} : politique {m.group(1)} modifiée sur {m.group(2)}")
    for m in re.finditer(r"CREATE TRIGGER (\w+) BEFORE TRUNCATE ON (\w+)(.*?);", sql, _S):
        if REFUS_TRUNCATE in _espaces(m.group(3)):
            etat.declencheurs.setdefault(m.group(2).lower(), set()).add(m.group(1).lower())
    for m in re.finditer(r"DROP TRIGGER (?:IF EXISTS )?(\w+) ON (\w+)", sql, _I):
        etat.declencheurs.get(m.group(2).lower(), set()).discard(m.group(1).lower())
    f = re.search(r"CREATE (?:OR REPLACE )?FUNCTION todo_proprietaire\(\)(.*?)\$\$(.*?)\$\$", sql, _S)
    if f:
        etat.fonction_vue = _espaces(f.group(2)) == f"SELECT {FONCTION}" and "SECURITY DEFINER" not in f.group(1).upper()
        if not etat.fonction_vue:
            etat.constats.append(f"{nom} : todo_proprietaire() ne lit pas la variable de transaction telle quelle")


def _etat(migrations: list[tuple[str, str]]) -> _Etat:
    etat = _Etat()
    for nom, texte in migrations:
        _lire(etat, nom, texte)
    return etat


def tables_sous_politique(migrations: list[tuple[str, str]]) -> set[str]:
    """Les tables à propriétaire hors exceptions : celles qui doivent être sous politique."""
    return _etat(migrations).tables - EXCEPTIONS


def constats(migrations: list[tuple[str, str]]) -> list[str]:
    """`migrations` : (nom, texte up) dans l'ordre. Rend la liste des manquements."""
    etat = _etat(migrations)
    sortie = list(etat.constats)
    sous_politique = etat.tables - EXCEPTIONS
    for t in sorted(sous_politique):
        if t not in etat.enable:
            sortie.append(f"{t} : ENABLE ROW LEVEL SECURITY absent")
        if t not in etat.force:
            sortie.append(f"{t} : FORCE ROW LEVEL SECURITY absent")
        if etat.politiques.get(t) != [POLITIQUE]:
            sortie.append(f"{t} : politique attendue unique « {POLITIQUE} », trouvé {etat.politiques.get(t)}")
        if not etat.declencheurs.get(t):
            sortie.append(f"{t} : déclencheur BEFORE TRUNCATE sur {REFUS_TRUNCATE} absent")
    for enfant, parent in etat.references:
        if parent in sous_politique and enfant not in sous_politique:
            sortie.append(f"{enfant} : référence la table sous politique {parent} sans être sous politique")
    for t in sorted(EXCEPTIONS & set(etat.politiques)):
        sortie.append(f"{t} : exception de l'ADR-008 sous politique (la liste ne serait plus exacte)")
    if sous_politique and not etat.fonction_vue:
        sortie.append("todo_proprietaire() n'est définie par aucune migration")
    return sortie


def lire_dossier(dossier: Path) -> list[tuple[str, str]]:
    return [(p.name, p.read_text(encoding="utf-8")) for p in sorted(dossier.glob("*.up.sql"))]


if __name__ == "__main__":
    racine = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
    manques = constats(lire_dossier(racine / "database" / "migrations" / "pending"))
    for ligne in manques:
        print(f"  ✗ R1 {ligne}")
    sys.exit(1 if manques else 0)
