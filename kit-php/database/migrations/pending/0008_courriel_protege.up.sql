-- Courriel protégé (ADR-002, point 11, comme kit-fastapi et kit-actix) : sous
-- TODO_PROTECTION=par-personne, `email` porte le chiffré `pp1:` sous la clé de la personne et
-- `email_index` son index aveugle (`vault:v1:…`, HMAC calculé par le service de clés) ; aux
-- anciens standards, l'index EST le courriel normalisé. L'unicité et la recherche passent par
-- l'index. Réversible via 0008_courriel_protege.down.sql (refusée tant qu'un courriel est protégé).
-- SQL portable MySQL 8 / MariaDB.
ALTER TABLE accounts ADD COLUMN email_index VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL;
UPDATE accounts SET email_index = email;
ALTER TABLE accounts
  MODIFY email_index VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  ADD UNIQUE KEY uq_accounts_email_index (email_index),
  DROP INDEX uq_accounts_email,
  MODIFY email TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL;
