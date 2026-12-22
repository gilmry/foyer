-- Annule 0007_identite_deleguee. Échoue (et c'est voulu) tant qu'un compte délégué existe : rétablir
-- NOT NULL sur le mot de passe le refuse. Supprimer des comptes ne se fait pas par une migration.
DROP TABLE oidc_requests;
ALTER TABLE accounts DROP CONSTRAINT uq_accounts_externe;
ALTER TABLE accounts DROP CONSTRAINT ck_accounts_interne_ou_delegue;
ALTER TABLE accounts DROP CONSTRAINT ck_accounts_externe;
ALTER TABLE accounts ALTER COLUMN password_hash SET NOT NULL;
ALTER TABLE accounts ALTER COLUMN email_index SET NOT NULL;
ALTER TABLE accounts DROP COLUMN external_subject;
ALTER TABLE accounts DROP COLUMN external_issuer;
