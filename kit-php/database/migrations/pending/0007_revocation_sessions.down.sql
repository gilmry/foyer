-- Annule 0007_revocation_sessions : une révocation déjà posée est oubliée (les jetons révoqués,
-- eux, restent supprimés).
ALTER TABLE accounts DROP COLUMN sessions_revoquees_a;
