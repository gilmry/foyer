-- Réversion de 0004_title_protege.up.sql. Refusée par MySQL (mode strict) tant qu'un libellé
-- protégé dépasse 255 caractères : on ne tronque jamais un chiffré (il deviendrait illisible).
ALTER TABLE todos MODIFY title VARCHAR(255) NOT NULL;
