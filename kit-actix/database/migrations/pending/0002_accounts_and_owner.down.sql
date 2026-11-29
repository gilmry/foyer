-- Annule 0002_accounts_and_owner.up.sql : les todos perdent leur propriétaire, comptes, essais et jetons disparaissent.
DROP INDEX IF EXISTS idx_todos_owner;
ALTER TABLE todos DROP COLUMN IF EXISTS owner_id;
DROP TABLE IF EXISTS oidc_requests;
DROP INDEX IF EXISTS idx_auth_tokens_account;
DROP INDEX IF EXISTS idx_login_attempts_updated;
DROP TABLE IF EXISTS login_attempts;
DROP TABLE IF EXISTS auth_tokens;
DROP INDEX IF EXISTS uq_accounts_externe;
DROP INDEX IF EXISTS uq_accounts_email_interne;
DROP TABLE IF EXISTS accounts;
