-- Identité et cloisonnement (foyer#32). Réversible via 0002_accounts_and_owner.down.sql (gate G2).
-- SQL portable : identifiants UUID tirés par l'application, horodatages fournis par l'application.
-- Aucun compte n'est posé ici (gate verify) : un compte de démonstration finit en production.
CREATE TABLE IF NOT EXISTS accounts (
  id VARCHAR(64) NOT NULL PRIMARY KEY,
  email VARCHAR(254) NOT NULL,
  -- Empreinte Argon2id (format PHC) ; le mot de passe clair n'est jamais stocké. NULL pour un
  -- compte dont l'authentification est déléguée à un fournisseur OpenID Connect.
  password_hash VARCHAR(255) NULL,
  -- Identité déléguée (TODO_IDENTITE=oidc) : émetteur et sujet du fournisseur. Un compte délégué
  -- n'est JAMAIS rattaché à un compte interne par son courriel (prise de compte).
  external_issuer VARCHAR(255) NULL,
  external_subject VARCHAR(255) NULL,
  created_at TIMESTAMPTZ NOT NULL,
  CHECK ((external_issuer IS NULL) = (external_subject IS NULL)),
  CHECK (password_hash IS NOT NULL OR external_subject IS NOT NULL)
);
-- Courriel unique parmi les comptes internes ; un compte délégué est identifié par (émetteur, sujet).
CREATE UNIQUE INDEX IF NOT EXISTS uq_accounts_email_interne ON accounts (email) WHERE external_subject IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_accounts_externe ON accounts (external_issuer, external_subject);

-- Essais de connexion, par SUJET : l'empreinte SHA-256 du courriel saisi, jamais le courriel, et
-- qu'un compte existe ou non (sans quoi le verrou révélerait qui a un compte). Verrouillage
-- croissant ; les échecs sont oubliés après un jour sans essai, et la ligne est alors purgée.
CREATE TABLE IF NOT EXISTS login_attempts (
  subject CHAR(64) NOT NULL PRIMARY KEY,
  failures INTEGER NOT NULL,
  locked_until TIMESTAMPTZ NULL,
  updated_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_login_attempts_updated ON login_attempts (updated_at);

-- Sessions (cookie) et jetons porteurs : seule l'empreinte SHA-256 de la valeur est conservée.
CREATE TABLE IF NOT EXISTS auth_tokens (
  digest CHAR(64) NOT NULL PRIMARY KEY,
  kind VARCHAR(16) NOT NULL CHECK (kind IN ('session', 'bearer')),
  account_id VARCHAR(64) NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_auth_tokens_account ON auth_tokens (account_id);

-- Demandes d'authentification déléguée en cours (OpenID Connect) : état (en empreinte), vérificateur
-- PKCE et nonce, dix minutes, usage unique. En base et non en mémoire : la demande survit à un
-- redémarrage et tient avec plusieurs processus.
CREATE TABLE IF NOT EXISTS oidc_requests (
  state_digest CHAR(64) NOT NULL PRIMARY KEY,
  code_verifier VARCHAR(128) NOT NULL,
  nonce VARCHAR(128) NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL
);

-- Propriétaire de chaque todo. Nullable en base : un todo antérieur à cette migration reste là,
-- visible de personne, jusqu'à ce que l'opérateur le rattache (`accounts adopt <courriel>`).
-- L'application, elle, n'écrit jamais de todo sans propriétaire (invariant du domaine).
ALTER TABLE todos ADD COLUMN owner_id VARCHAR(64) NULL REFERENCES accounts (id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS idx_todos_owner ON todos (owner_id, created_at);
