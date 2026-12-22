-- Révocation des sessions d'un compte (remise à zéro du second facteur par l'opérateur) : les
-- sessions ouvertes AVANT cet instant (secondes Unix) sont refusées à leur requête suivante.
-- Réversible via 0007_revocation_sessions.down.sql (gate plancher G2). SQL portable MySQL 8 / MariaDB.
ALTER TABLE accounts ADD COLUMN sessions_revoquees_a BIGINT NULL;
