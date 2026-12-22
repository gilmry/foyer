-- Annule 0003_second_factor : les sessions partielles sont supprimées avant de rétablir la
-- contrainte (elles ne valent rien sans le second facteur).
DELETE FROM auth_tokens WHERE kind NOT IN ('session', 'bearer');
ALTER TABLE auth_tokens DROP CONSTRAINT auth_tokens_kind_check;
ALTER TABLE auth_tokens ADD CONSTRAINT auth_tokens_kind_check CHECK (kind IN ('session', 'bearer'));
DROP TABLE recovery_codes;
DROP TABLE second_factors;
