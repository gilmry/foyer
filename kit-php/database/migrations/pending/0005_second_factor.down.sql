-- Annule 0005_second_factor : les facteurs, codes et sessions partielles sont perdus (chaque
-- compte repartira de l'enrôlement si la migration est rejouée).
DROP TABLE preauth_sessions;
DROP TABLE recovery_codes;
DROP TABLE second_factors;
