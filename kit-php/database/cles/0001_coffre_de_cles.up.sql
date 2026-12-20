-- Coffre de clés (ADR-002, point 2) : base SÉPARÉE de la base métier, son propre login sans
-- privilège. Appliqué par `KIT_MIGRATIONS_DIR=database/cles DB_NAME=<coffre> … php bin/migrate.php up`.
-- Les clés de personne n'y sont conservées qu'ENVELOPPÉES par la clé maîtresse.
CREATE TABLE cles_personnes (
  cle_id VARCHAR(64) NOT NULL,
  -- Identifiant interne de la personne (jamais son courriel).
  personne_id VARCHAR(64) NOT NULL,
  cle_enveloppee VARCHAR(512) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  -- Une seule clé active par personne (MySQL n'a pas d'index partiel : colonne générée unique).
  active TINYINT(1) NOT NULL,
  active_pour VARCHAR(64) GENERATED ALWAYS AS (IF(active = 1, personne_id, NULL)) STORED,
  cree_le DATETIME NOT NULL,
  PRIMARY KEY (cle_id),
  UNIQUE KEY uq_cles_personnes_active (active_pour),
  KEY idx_cles_personnes_personne (personne_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- Journal des destructions : identifiant technique, date, fin de rétention, motif. Ni personne, ni
-- courriel. Après la restauration d'une sauvegarde de `cles_personnes`, on REJOUE ce journal
-- (`php bin/account.php replay-journal`) : une personne effacée le reste.
CREATE TABLE destructions (
  cle_id VARCHAR(64) NOT NULL,
  detruite_le DATETIME NOT NULL,
  fin_retention DATETIME NOT NULL,
  motif VARCHAR(16) NOT NULL,
  PRIMARY KEY (cle_id),
  CONSTRAINT ck_destructions_motif CHECK (motif IN ('effacement', 'compromission'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;
