"""Seconde barrière du cloisonnement, lue dans les migrations sans base (ADR-004, SEC-K39).

Le comparateur du gate `integration` lit le schéma migré et fait foi ; cette lecture statique rend
les mutants de la migration jouables par le gate `mutants`, sans PostgreSQL."""
from __future__ import annotations

import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "harness"))

import politique_de_ligne as pl  # noqa: E402

MIGRATIONS = ROOT / "database" / "migrations" / "pending"

TABLE = """CREATE TABLE notes (
  id VARCHAR(64) NOT NULL PRIMARY KEY,
  owner_id VARCHAR(64) NOT NULL REFERENCES accounts (id)
);
"""
FONCTION = """CREATE FUNCTION todo_proprietaire() RETURNS VARCHAR LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('todo.owner_id', true), '')
$$;
"""
BARRIERE = """ALTER TABLE notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE notes FORCE ROW LEVEL SECURITY;
CREATE POLICY notes_proprietaire ON notes
  USING (owner_id = todo_proprietaire()) WITH CHECK (owner_id = todo_proprietaire());
CREATE TRIGGER notes_sans_truncate BEFORE TRUNCATE ON notes
  FOR EACH STATEMENT EXECUTE FUNCTION todo_refuser_truncate();
"""


def _constats(*textes: str) -> list[str]:
    return pl.constats([(f"{i:04d}.up.sql", t) for i, t in enumerate(textes)])


def test_les_migrations_du_kit_mettent_chaque_table_a_proprietaire_sous_politique():
    """SEC-K39 : la table des todos est sous politique forcée, exacte, protégée de TRUNCATE."""
    migrations = pl.lire_dossier(MIGRATIONS)
    assert pl.tables_sous_politique(migrations) == {"todos"}
    assert pl.constats(migrations) == []


def test_une_table_a_proprietaire_complete_n_a_aucun_constat():
    """SEC-K39 : le modèle d'une nouvelle entité à propriétaire."""
    assert _constats(TABLE, FONCTION + BARRIERE) == []


@pytest.mark.parametrize("retire, attendu", [
    ("ALTER TABLE notes ENABLE ROW LEVEL SECURITY;\n", "ENABLE ROW LEVEL SECURITY absent"),
    ("ALTER TABLE notes FORCE ROW LEVEL SECURITY;\n", "FORCE ROW LEVEL SECURITY absent"),
    ("CREATE TRIGGER notes_sans_truncate BEFORE TRUNCATE ON notes\n"
     "  FOR EACH STATEMENT EXECUTE FUNCTION todo_refuser_truncate();\n", "BEFORE TRUNCATE"),
])
def test_une_piece_manquante_de_la_barriere_rougit(retire, attendu):
    """SEC-K39 : sans FORCE, le login propriétaire de la table passerait outre la politique."""
    sortie = _constats(TABLE, FONCTION + BARRIERE.replace(retire, ""))
    assert any(attendu in c for c in sortie), sortie


def test_une_nouvelle_table_a_proprietaire_sans_politique_rougit():
    """SEC-K39 : toute table qui porte owner_id entre sous politique, pas seulement les todos."""
    sortie = _constats(FONCTION, TABLE)
    assert "notes : ENABLE ROW LEVEL SECURITY absent" in sortie
    assert any("notes : politique attendue unique" in c for c in sortie)


@pytest.mark.parametrize("politique", [
    "USING (true) WITH CHECK (owner_id = todo_proprietaire())",
    "USING (owner_id = todo_proprietaire())",
    "USING (owner_id = todo_proprietaire() OR owner_id IS NULL) WITH CHECK (owner_id = todo_proprietaire())",
])
def test_une_politique_ouverte_ou_sans_controle_d_ecriture_rougit(politique):
    """SEC-K39 : la politique est unique et exacte (lecture ET écriture bornées au propriétaire)."""
    barriere = BARRIERE.replace(
        "USING (owner_id = todo_proprietaire()) WITH CHECK (owner_id = todo_proprietaire())", politique)
    assert any("politique attendue unique" in c for c in _constats(TABLE, FONCTION + barriere))


def test_une_seconde_politique_permissive_rougit():
    """SEC-K39 : deux politiques permissives s'additionnent (OU) ; une seule est admise."""
    seconde = "CREATE POLICY notes_tout ON notes USING (true);\n"
    assert any("politique attendue unique" in c for c in _constats(TABLE, FONCTION + BARRIERE + seconde))


@pytest.mark.parametrize("retrait, attendu", [
    ("ALTER TABLE notes NO FORCE ROW LEVEL SECURITY;", "FORCE retiré"),
    ("ALTER TABLE notes DISABLE ROW LEVEL SECURITY;", "RLS désactivée"),
    ("DROP POLICY notes_proprietaire ON notes;", "politique notes_proprietaire retirée"),
    ("ALTER POLICY notes_proprietaire ON notes USING (true);", "politique notes_proprietaire modifiée"),
    ("DROP TRIGGER notes_sans_truncate ON notes;", "BEFORE TRUNCATE"),
])
def test_une_migration_suivante_qui_defait_la_barriere_rougit(retrait, attendu):
    """SEC-K39 : une migration ultérieure ne retire ni ne modifie la barrière."""
    sortie = _constats(TABLE, FONCTION + BARRIERE, retrait + "\n")
    assert any(attendu in c for c in sortie), sortie


@pytest.mark.parametrize("fonction", [
    FONCTION.replace("LANGUAGE sql STABLE", "LANGUAGE sql STABLE SECURITY DEFINER"),
    FONCTION.replace("NULLIF(current_setting('todo.owner_id', true), '')", "current_setting('todo.owner_id')"),
    FONCTION.replace("todo.owner_id", "todo.autre"),
    FONCTION.replace("SELECT NULLIF(current_setting('todo.owner_id', true), '')",
                     "SELECT COALESCE(NULLIF(current_setting('todo.owner_id', true), ''), 'a')"),
    "",
])
def test_la_fonction_du_proprietaire_lit_la_variable_de_transaction_telle_quelle(fonction):
    """SEC-K39 : sans variable (ou vide), aucun propriétaire, aucune ligne ; jamais SECURITY DEFINER."""
    assert _constats(TABLE, fonction + BARRIERE) != []


def test_une_table_qui_reference_une_table_sous_politique_y_entre_aussi():
    """SEC-K39 : une jointure depuis une table sans politique contournerait la barrière."""
    pieces = TABLE + "CREATE TABLE pieces (\n  id VARCHAR(64) NOT NULL PRIMARY KEY,\n" \
                     "  note_id VARCHAR(64) NOT NULL REFERENCES notes (id)\n);\n"
    sortie = _constats(pieces, FONCTION + BARRIERE)
    assert "pieces : référence la table sous politique notes sans être sous politique" in sortie


def test_une_table_supprimee_sort_de_la_lecture():
    assert _constats(TABLE, FONCTION + BARRIERE, "DROP TABLE notes;\n") == []


def test_les_commentaires_ne_comptent_pas():
    """SEC-K39 : une barrière commentée n'est pas une barrière."""
    commente = "\n".join("-- " + ligne for ligne in BARRIERE.splitlines()) + "\n"
    assert any("FORCE ROW LEVEL SECURITY absent" in c for c in _constats(TABLE, FONCTION + commente))
