-- Protection par personne : un libellé chiffré (`pp1:<clé>:<base64>`) dépasse 255 caractères.
-- La borne métier (255 caractères) reste dans le domaine. Réversible : le .down.sql refuse de
-- tronquer un libellé chiffré.
ALTER TABLE todos ALTER COLUMN title TYPE TEXT;
