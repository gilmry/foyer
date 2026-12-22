-- Seconde barrière du cloisonnement (ADR-004 du kit, proposé) : la table des tâches devient privée
-- (`todos_lignes`) ; l'application lit et écrit la vue `todos`, qui ne rend que les lignes du
-- propriétaire posé par SA connexion (`todo_contexte`, par CONNECTION_ID(), posé depuis moins de
-- cinq minutes). `WITH CHECK OPTION` refuse toute écriture qui sortirait de la vue. Ni variable de
-- session (refusée dans une vue, 1351), ni fonction stockée ni déclencheur (exigent SUPER sous
-- journal binaire, 1419) : seuls des objets que tout compte propriétaire de sa base peut créer.
-- Le DEFINER des vues est le compte qui joue les migrations. Réversible via
-- 0006_seconde_barriere.down.sql (gate plancher G2). SQL portable MySQL 8 / MariaDB.
RENAME TABLE todos TO todos_lignes;

CREATE TABLE todo_contexte (
  connexion BIGINT UNSIGNED NOT NULL,
  owner_id VARCHAR(64) NOT NULL,
  pose_a BIGINT NOT NULL,
  PRIMARY KEY (connexion)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Une connexion ne voit, ne pose et ne retire que SON contexte.
CREATE SQL SECURITY DEFINER VIEW mon_contexte AS
  SELECT connexion, owner_id, pose_a FROM todo_contexte WHERE connexion = CONNECTION_ID()
  WITH CASCADED CHECK OPTION;

CREATE SQL SECURITY DEFINER VIEW todos AS
  SELECT id, owner_id, title, done, created_at, updated_at FROM todos_lignes
  WHERE owner_id = (SELECT c.owner_id FROM todo_contexte c
                    WHERE c.connexion = CONNECTION_ID() AND c.pose_a >= UNIX_TIMESTAMP() - 300)
  WITH CASCADED CHECK OPTION;
