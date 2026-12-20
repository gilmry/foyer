"""Seconde barrière du cloisonnement, lue dans les migrations sans base (ADR-008, SEC-K23).

Le comparateur du gate `integration` (`src/bin/integration.rs`) lit le schéma migré et fait foi ;
cette lecture statique rend les mutants de la migration jouables par le gate `mutants`, sans
PostgreSQL. Mêmes cas que kit-fastapi (`tests/harness/test_politique_de_ligne.py`), en unittest
(bibliothèque standard : le kit n'a pas pytest). Joué par `python3 -I` (gates `verify` et `mutants`).
"""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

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


class PolitiqueDeLigne(unittest.TestCase):
    def test_les_migrations_du_kit_mettent_chaque_table_a_proprietaire_sous_politique(self):
        """SEC-K23 : la table des todos est sous politique forcée, exacte, protégée de TRUNCATE."""
        migrations = pl.lire_dossier(MIGRATIONS)
        self.assertEqual(pl.tables_sous_politique(migrations), {"todos"})
        self.assertEqual(pl.constats(migrations), [])

    def test_une_table_a_proprietaire_complete_n_a_aucun_constat(self):
        """SEC-K23 : le modèle d'une nouvelle entité à propriétaire."""
        self.assertEqual(_constats(TABLE, FONCTION + BARRIERE), [])

    def test_une_piece_manquante_de_la_barriere_rougit(self):
        """SEC-K23 : sans FORCE, le login propriétaire de la table passerait outre la politique."""
        for retire, attendu in [
            ("ALTER TABLE notes ENABLE ROW LEVEL SECURITY;\n", "ENABLE ROW LEVEL SECURITY absent"),
            ("ALTER TABLE notes FORCE ROW LEVEL SECURITY;\n", "FORCE ROW LEVEL SECURITY absent"),
            ("CREATE TRIGGER notes_sans_truncate BEFORE TRUNCATE ON notes\n"
             "  FOR EACH STATEMENT EXECUTE FUNCTION todo_refuser_truncate();\n", "BEFORE TRUNCATE"),
        ]:
            with self.subTest(attendu=attendu):
                sortie = _constats(TABLE, FONCTION + BARRIERE.replace(retire, ""))
                self.assertTrue(any(attendu in c for c in sortie), sortie)

    def test_une_nouvelle_table_a_proprietaire_sans_politique_rougit(self):
        """SEC-K23 : toute table qui porte owner_id entre sous politique, pas seulement les todos."""
        sortie = _constats(FONCTION, TABLE)
        self.assertIn("notes : ENABLE ROW LEVEL SECURITY absent", sortie)
        self.assertTrue(any("notes : politique attendue unique" in c for c in sortie))

    def test_une_politique_ouverte_ou_sans_controle_d_ecriture_rougit(self):
        """SEC-K23 : la politique est unique et exacte (lecture ET écriture bornées au propriétaire)."""
        for politique in [
            "USING (true) WITH CHECK (owner_id = todo_proprietaire())",
            "USING (owner_id = todo_proprietaire())",
            "USING (owner_id = todo_proprietaire() OR owner_id IS NULL) WITH CHECK (owner_id = todo_proprietaire())",
        ]:
            with self.subTest(politique=politique):
                barriere = BARRIERE.replace(
                    "USING (owner_id = todo_proprietaire()) WITH CHECK (owner_id = todo_proprietaire())", politique)
                self.assertTrue(any("politique attendue unique" in c for c in _constats(TABLE, FONCTION + barriere)))

    def test_une_seconde_politique_permissive_rougit(self):
        """SEC-K23 : deux politiques permissives s'additionnent (OU) ; une seule est admise."""
        seconde = "CREATE POLICY notes_tout ON notes USING (true);\n"
        self.assertTrue(any("politique attendue unique" in c for c in _constats(TABLE, FONCTION + BARRIERE + seconde)))

    def test_une_migration_suivante_qui_defait_la_barriere_rougit(self):
        """SEC-K23 : une migration ultérieure ne retire ni ne modifie la barrière."""
        for retrait, attendu in [
            ("ALTER TABLE notes NO FORCE ROW LEVEL SECURITY;", "FORCE retiré"),
            ("ALTER TABLE notes DISABLE ROW LEVEL SECURITY;", "RLS désactivée"),
            ("DROP POLICY notes_proprietaire ON notes;", "politique notes_proprietaire retirée"),
            ("ALTER POLICY notes_proprietaire ON notes USING (true);", "politique notes_proprietaire modifiée"),
            ("DROP TRIGGER notes_sans_truncate ON notes;", "BEFORE TRUNCATE"),
        ]:
            with self.subTest(retrait=retrait):
                sortie = _constats(TABLE, FONCTION + BARRIERE, retrait + "\n")
                self.assertTrue(any(attendu in c for c in sortie), sortie)

    def test_la_fonction_du_proprietaire_lit_la_variable_de_transaction_telle_quelle(self):
        """SEC-K23 : sans variable (ou vide), aucun propriétaire, aucune ligne ; jamais SECURITY DEFINER."""
        for fonction in [
            FONCTION.replace("LANGUAGE sql STABLE", "LANGUAGE sql STABLE SECURITY DEFINER"),
            FONCTION.replace("NULLIF(current_setting('todo.owner_id', true), '')", "current_setting('todo.owner_id')"),
            FONCTION.replace("todo.owner_id", "todo.autre"),
            FONCTION.replace("SELECT NULLIF(current_setting('todo.owner_id', true), '')",
                             "SELECT COALESCE(NULLIF(current_setting('todo.owner_id', true), ''), 'a')"),
            "",
        ]:
            with self.subTest(fonction=fonction):
                self.assertNotEqual(_constats(TABLE, fonction + BARRIERE), [])

    def test_une_table_qui_reference_une_table_sous_politique_y_entre_aussi(self):
        """SEC-K23 : une jointure depuis une table sans politique contournerait la barrière."""
        pieces = TABLE + "CREATE TABLE pieces (\n  id VARCHAR(64) NOT NULL PRIMARY KEY,\n" \
                         "  note_id VARCHAR(64) NOT NULL REFERENCES notes (id)\n);\n"
        sortie = _constats(pieces, FONCTION + BARRIERE)
        self.assertIn("pieces : référence la table sous politique notes sans être sous politique", sortie)

    def test_une_table_supprimee_sort_de_la_lecture(self):
        self.assertEqual(_constats(TABLE, FONCTION + BARRIERE, "DROP TABLE notes;\n"), [])

    def test_les_commentaires_ne_comptent_pas(self):
        """SEC-K23 : une barrière commentée n'est pas une barrière."""
        commente = "\n".join("-- " + ligne for ligne in BARRIERE.splitlines()) + "\n"
        self.assertTrue(any("FORCE ROW LEVEL SECURITY absent" in c for c in _constats(TABLE, FONCTION + commente)))


if __name__ == "__main__":
    unittest.main()
