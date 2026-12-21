-- Second facteur (ADR-003) : facteur TOTP (secret chiffré au repos, dernier pas accepté), codes de
-- récupération sous empreinte HMAC à clé d'instance, sessions partielles sous empreinte.
-- Réversible via 0005_second_factor.down.sql (gate plancher G2). SQL portable MySQL 8 / MariaDB.
CREATE TABLE second_factors (
  account_id VARCHAR(64) NOT NULL,
  secret_chiffre VARCHAR(255) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  actif TINYINT(1) NOT NULL DEFAULT 0,
  dernier_pas BIGINT NULL,
  en_attente_jusqua BIGINT NULL,
  PRIMARY KEY (account_id),
  CONSTRAINT fk_second_factors_account FOREIGN KEY (account_id) REFERENCES accounts (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE recovery_codes (
  code_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  account_id VARCHAR(64) NOT NULL,
  utilise_a BIGINT NULL,
  PRIMARY KEY (code_hash),
  KEY idx_recovery_codes_account (account_id),
  CONSTRAINT fk_recovery_codes_account FOREIGN KEY (account_id) REFERENCES accounts (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE preauth_sessions (
  token_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  account_id VARCHAR(64) NOT NULL,
  etape VARCHAR(16) NOT NULL,
  expire_a BIGINT NOT NULL,
  PRIMARY KEY (token_hash),
  KEY idx_preauth_account (account_id),
  KEY idx_preauth_expire (expire_a),
  CONSTRAINT fk_preauth_account FOREIGN KEY (account_id) REFERENCES accounts (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
