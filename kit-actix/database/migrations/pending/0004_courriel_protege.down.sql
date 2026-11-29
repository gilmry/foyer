-- Échoue (et c'est voulu) tant qu'un courriel est chiffré ou indexé par HMAC : la contrainte refuse
-- un index qui n'est pas le courriel lui-même. Un courriel chiffré ne redevient jamais clair en
-- masse : on ne descend cette migration que sur une base restée aux anciens standards.
ALTER TABLE accounts ADD CONSTRAINT ck_accounts_index_clair CHECK (email_index = email);
ALTER TABLE accounts DROP CONSTRAINT ck_accounts_index_clair;
DROP INDEX IF EXISTS uq_accounts_email_index_interne;
ALTER TABLE accounts DROP COLUMN email_index;
ALTER TABLE accounts ALTER COLUMN email TYPE VARCHAR(254);
CREATE UNIQUE INDEX IF NOT EXISTS uq_accounts_email_interne ON accounts (email) WHERE external_subject IS NULL;
