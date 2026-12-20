-- Réversion de 0005_row_level_security.up.sql (gate plancher G2) : la table des todos sort de la
-- politique de ligne ; le cloisonnement ne tient plus que par le port.
DROP TRIGGER IF EXISTS todos_sans_truncate ON todos;
DROP POLICY IF EXISTS todos_proprietaire ON todos;
ALTER TABLE todos NO FORCE ROW LEVEL SECURITY;
ALTER TABLE todos DISABLE ROW LEVEL SECURITY;
DROP FUNCTION IF EXISTS todo_refuser_truncate();
DROP FUNCTION IF EXISTS todo_proprietaire();
