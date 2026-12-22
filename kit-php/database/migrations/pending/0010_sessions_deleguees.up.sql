-- Sessions de l'adaptateur vanilla en identité déléguée (ADR-005, TODO_IDENTITE=oidc). Le
-- navigateur ne porte qu'un aléa dans un cookie HttpOnly ; la table n'en garde que l'empreinte
-- HMAC (TokenFingerprint), le compte et deux instants (secondes Unix) : l'ouverture, pour la durée
-- maximale, la révocation et l'émission d'un jeton porteur, et le dernier usage, pour l'inactivité.
-- apiplatform garde ses sessions en fichiers (Symfony) ; PHP sans framework ne garde rien entre
-- deux requêtes. Aucun propriétaire de ligne : hors de la seconde barrière (ADR-004), comme
-- access_tokens. Réversible via 0010_sessions_deleguees.down.sql. SQL portable MySQL 8 / MariaDB.
CREATE TABLE web_sessions (
  session_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  account_id VARCHAR(64) NOT NULL,
  created_at BIGINT NOT NULL,
  last_seen_at BIGINT NOT NULL,
  PRIMARY KEY (session_hash),
  KEY idx_web_sessions_account (account_id),
  CONSTRAINT fk_web_sessions_account FOREIGN KEY (account_id) REFERENCES accounts (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
