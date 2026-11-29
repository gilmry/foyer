-- Échoue (et c'est voulu) si un libellé dépasse 255 caractères : on ne tronque jamais un chiffré.
ALTER TABLE todos ALTER COLUMN title TYPE VARCHAR(255);
