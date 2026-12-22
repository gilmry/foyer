-- Échoue (et c'est voulu) tant qu'un courriel est chiffré ou indexé par HMAC : la contrainte refuse
-- un index qui n'est pas le courriel lui-même. Un courriel chiffré ne redevient jamais clair en
-- masse par une migration : revenir aux anciens standards passe par l'application.
ALTER TABLE accounts ADD CONSTRAINT ck_accounts_index_clair CHECK (email_index = email);
ALTER TABLE accounts DROP CONSTRAINT ck_accounts_index_clair;
ALTER TABLE accounts DROP CONSTRAINT accounts_email_index_key;
ALTER TABLE accounts DROP COLUMN email_index;
ALTER TABLE accounts ALTER COLUMN email TYPE VARCHAR(254);
ALTER TABLE accounts ADD CONSTRAINT accounts_email_key UNIQUE (email);
