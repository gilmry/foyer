-- Seconde barrière du cloisonnement en base (ADR-008). Réversible via
-- 0005_row_level_security.down.sql. Aucune donnée touchée, aucun rôle ni droit posé ici.
--
-- La première barrière est le port : chaque requête des dépôts porte `owner_id = $1`. Celle-ci
-- tient si une requête l'oublie : PostgreSQL ne rend, ne modifie et n'accepte que les lignes du
-- propriétaire déclaré pour la transaction, même pour le login applicatif propriétaire de la
-- table (FORCE). Le login n'a ni BYPASSRLS ni superutilisateur (gate integration, SEC-K22).

-- Le propriétaire de la transaction : posé par l'unité de travail des dépôts des todos par
-- set_config('todo.owner_id', …, true), jamais pour la session. Sans variable (ou vide) : NULL,
-- aucune ligne. Ni SECURITY DEFINER ni propriétaire autre que le login applicatif.
CREATE FUNCTION todo_proprietaire() RETURNS VARCHAR LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('todo.owner_id', true), '')
$$;

-- TRUNCATE ne passe pas par la politique de ligne : refusé sur toute table sous politique.
CREATE FUNCTION todo_refuser_truncate() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'TRUNCATE refusé sur une table sous politique de ligne (ADR-008)'
    USING ERRCODE = 'insufficient_privilege';
END
$$;

ALTER TABLE todos ENABLE ROW LEVEL SECURITY;
ALTER TABLE todos FORCE ROW LEVEL SECURITY;
CREATE POLICY todos_proprietaire ON todos
  USING (owner_id = todo_proprietaire()) WITH CHECK (owner_id = todo_proprietaire());
CREATE TRIGGER todos_sans_truncate BEFORE TRUNCATE ON todos
  FOR EACH STATEMENT EXECUTE FUNCTION todo_refuser_truncate();
