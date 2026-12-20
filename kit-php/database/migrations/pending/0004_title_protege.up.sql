-- Protection par personne (ADR-002) : un libellé protégé s'écrit `pp1:<clé>:<base64>`, plus long
-- que les 255 caractères du libellé en clair. La règle des 255 caractères reste au domaine
-- (TodoRules::TITLE_MAX), sur le texte clair. Réversible via 0004_title_protege.down.sql.
ALTER TABLE todos MODIFY title TEXT NOT NULL;
