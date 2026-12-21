-- Identité déléguée (ADR-006, TODO_IDENTITE=oidc). Un compte délégué est désigné par l'émetteur et
-- le sujet du fournisseur OpenID Connect ; il n'a ni mot de passe ni index de courriel : il n'est
-- JAMAIS rattaché à un compte interne par son courriel (prise de compte). Réversible : le .down.sql
-- refuse tant qu'un compte délégué existe.
ALTER TABLE accounts ALTER COLUMN password_hash DROP NOT NULL;
ALTER TABLE accounts ALTER COLUMN email_index DROP NOT NULL;
ALTER TABLE accounts ADD COLUMN external_issuer VARCHAR(255) NULL;
ALTER TABLE accounts ADD COLUMN external_subject VARCHAR(255) NULL;
ALTER TABLE accounts ADD CONSTRAINT ck_accounts_externe
  CHECK ((external_issuer IS NULL) = (external_subject IS NULL));
-- Interne : un mot de passe et un index ; délégué : ni l'un ni l'autre.
ALTER TABLE accounts ADD CONSTRAINT ck_accounts_interne_ou_delegue CHECK (
  (external_subject IS NULL AND password_hash IS NOT NULL AND email_index IS NOT NULL)
  OR (external_subject IS NOT NULL AND password_hash IS NULL AND email_index IS NULL));
ALTER TABLE accounts ADD CONSTRAINT uq_accounts_externe UNIQUE (external_issuer, external_subject);

-- Demandes d'authentification déléguée en cours : état (en empreinte SHA-256), vérificateur PKCE et
-- nonce, dix minutes, usage unique (consommées par DELETE … RETURNING). En base et non en mémoire :
-- la demande survit à un redémarrage et tient avec plusieurs processus.
CREATE TABLE oidc_requests (
  state_digest CHAR(64) NOT NULL PRIMARY KEY,
  code_verifier VARCHAR(128) NOT NULL,
  nonce VARCHAR(128) NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX idx_oidc_requests_expires_at ON oidc_requests (expires_at);
