-- Second facteur (ADR-003, contrat commun foyer#46). Réversible via 0003_second_factor.down.sql.
-- SQL portable (dates fournies par l'application). Aucun facteur ni code posé ici.
--
-- `second_factors` : au plus un facteur ACTIF et un enrôlement EN ATTENTE par compte (clé
-- `(account_id, active)`). Le secret TOTP n'est jamais en clair : `secret_encrypted` = nonce (12
-- octets) + chiffré + étiquette (16 octets), AES-256-GCM sous la clé d'instance TODO_MFA_KEY,
-- l'identifiant du compte en donnée associée ; `key_id` désigne la clé (rotation). `last_step` :
-- le dernier pas de 30 s accepté (rejeu refusé).
CREATE TABLE second_factors (
  account_id VARCHAR(64) NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
  active BOOLEAN NOT NULL,
  secret_encrypted BYTEA NOT NULL CHECK (octet_length(secret_encrypted) >= 48),
  key_id VARCHAR(64) NOT NULL,
  last_step BIGINT NULL CHECK (last_step IS NULL OR last_step >= 0),
  created_at TIMESTAMPTZ NOT NULL,
  activated_at TIMESTAMPTZ NULL,
  PRIMARY KEY (account_id, active),
  CHECK (active = (activated_at IS NOT NULL))
);

-- Codes de récupération : dix par compte, à usage unique, sous empreinte HMAC-SHA-256 à clé
-- d'instance (comme les jetons) ; la valeur claire n'est remise qu'une fois.
CREATE TABLE recovery_codes (
  code_hash CHAR(64) NOT NULL PRIMARY KEY,
  account_id VARCHAR(64) NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
  used_at TIMESTAMPTZ NULL
);
CREATE INDEX idx_recovery_codes_account ON recovery_codes (account_id);

-- Sessions partielles : `mfa` (mot de passe juste, code attendu) et `enrolement` (facteur à
-- enrôler). Elles n'ouvrent que les routes du second facteur.
ALTER TABLE auth_tokens DROP CONSTRAINT auth_tokens_kind_check;
ALTER TABLE auth_tokens ADD CONSTRAINT auth_tokens_kind_check
  CHECK (kind IN ('session', 'bearer', 'mfa', 'enrolement'));
