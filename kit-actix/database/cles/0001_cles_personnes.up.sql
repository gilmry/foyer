-- Coffre de clés (base SÉPARÉE de la base métier, ADR-019 de Sluis) : une clé de données par
-- personne, rangée ENVELOPPÉE par le service de clés (OpenBao, moteur transit). Sans le service de
-- clés, ce contenu ne déchiffre rien ; sans ce contenu, la base métier n'est que du chiffré.
-- Réversible via 0001_cles_personnes.down.sql.
CREATE TABLE IF NOT EXISTS cles_personnes (
  cle_id VARCHAR(64) NOT NULL PRIMARY KEY,
  -- Identifiant interne de la personne (jamais son courriel, ADR-041 point 9).
  personne_id VARCHAR(64) NOT NULL,
  cle_enveloppee BYTEA NOT NULL,
  -- Une seule clé active par personne ; les autres attendent leur destruction (renouvellement).
  active BOOLEAN NOT NULL,
  cree_le TIMESTAMPTZ NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_cles_personnes_active ON cles_personnes (personne_id) WHERE active;
CREATE INDEX IF NOT EXISTS idx_cles_personnes_personne ON cles_personnes (personne_id);

-- Journal des destructions : identifiant technique, date, fin de rétention, motif. Ni personne,
-- ni courriel. Après la restauration d'une sauvegarde de ce coffre, on REJOUE ce journal (les
-- clés qu'il nomme sont détruites à nouveau) : une personne effacée le reste.
CREATE TABLE IF NOT EXISTS destructions (
  cle_id VARCHAR(64) NOT NULL PRIMARY KEY,
  detruite_le TIMESTAMPTZ NOT NULL,
  fin_retention TIMESTAMPTZ NOT NULL,
  motif VARCHAR(16) NOT NULL CHECK (motif IN ('effacement', 'compromission'))
);
