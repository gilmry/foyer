-- Identité déléguée (ADR-005, TODO_IDENTITE=oidc), comme kit-fastapi (0007) et kit-actix. Un
-- compte délégué est désigné par l'émetteur et le sujet du fournisseur OpenID Connect ; il n'a ni
-- mot de passe ni index de courriel : il n'est JAMAIS rattaché à un compte interne par son courriel
-- (prise de compte), et findByEmail ne le trouve pas. Réversible via 0009_identite_deleguee.down.sql
-- (refusée tant qu'un compte délégué existe). SQL portable MySQL 8 / MariaDB.
ALTER TABLE accounts
  MODIFY password_hash VARCHAR(255) NULL,
  MODIFY email_index VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  ADD COLUMN external_issuer VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  ADD COLUMN external_subject VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL;
-- Interne : un mot de passe et un index ; délégué : ni l'un ni l'autre, et les deux identifiants
-- du fournisseur. Une clé unique admet plusieurs NULL : les comptes internes ne s'y gênent pas.
ALTER TABLE accounts
  ADD CONSTRAINT ck_accounts_interne_ou_delegue CHECK (
    (external_issuer IS NULL AND external_subject IS NULL AND password_hash IS NOT NULL AND email_index IS NOT NULL)
    OR (external_issuer IS NOT NULL AND external_subject IS NOT NULL AND password_hash IS NULL AND email_index IS NULL)),
  ADD UNIQUE KEY uq_accounts_externe (external_issuer, external_subject);

-- Demandes d'authentification déléguée en cours : état (en empreinte SHA-256), vérificateur PKCE
-- et nonce, dix minutes, usage unique (lues sous verrou puis supprimées, dans une transaction). En
-- base et non en session : PHP ne garde rien entre deux requêtes, et la demande tient avec
-- plusieurs processus. Aucun propriétaire de ligne : hors de la seconde barrière (ADR-004).
CREATE TABLE oidc_requests (
  state_digest CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  code_verifier VARCHAR(128) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  nonce VARCHAR(128) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  expires_at BIGINT NOT NULL,
  PRIMARY KEY (state_digest),
  KEY idx_oidc_requests_expires_at (expires_at)
) ENGINE=InnoDB;
