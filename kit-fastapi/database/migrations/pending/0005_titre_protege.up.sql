-- Protection par personne (ADR-005) : un titre protégé est rangé chiffré,
-- `pp1:<clé>:<base64>`, plus long que le titre clair. La longueur du titre reste bornée par le
-- domaine (règles du todo), plus par la colonne. Réversible via 0005_titre_protege.down.sql.
ALTER TABLE todos ALTER COLUMN title TYPE TEXT;
