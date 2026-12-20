-- Retour à VARCHAR(255) : refusé par la base tant qu'un titre protégé plus long y est rangé. C'est
-- voulu : on ne déchiffre pas en masse par une migration ; revenir aux anciens standards passe par
-- l'application, pas par le schéma.
ALTER TABLE todos ALTER COLUMN title TYPE VARCHAR(255);
