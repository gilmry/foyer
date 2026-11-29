-- Index aveugle du courriel (ADR-002, point 11). La recherche et l'unicité passent par
-- `email_index` : le courriel normalisé lui-même aux anciens standards (`TODO_PROTECTION=clair`),
-- son HMAC calculé par OpenBao aux nouveaux (la clé ne sort jamais du transit). `email` porte la
-- forme stockée : claire, ou chiffrée sous la clé de la personne (`pp1:…`, plus de 254 caractères).
-- Réversible : le .down.sql refuse tant qu'un courriel est chiffré ou indexé par HMAC.
ALTER TABLE accounts ALTER COLUMN email TYPE TEXT;
ALTER TABLE accounts ADD COLUMN email_index TEXT NULL;
UPDATE accounts SET email_index = email;
ALTER TABLE accounts ALTER COLUMN email_index SET NOT NULL;
DROP INDEX IF EXISTS uq_accounts_email_interne;
CREATE UNIQUE INDEX IF NOT EXISTS uq_accounts_email_index_interne ON accounts (email_index) WHERE external_subject IS NULL;
