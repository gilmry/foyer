-- Réversion de 0001_coffre_de_cles.up.sql : toutes les clés de personne sont perdues, donc toutes
-- les données protégées deviennent illisibles. À ne jouer que sur une base jetable.
DROP TABLE destructions;
DROP TABLE cles_personnes;
