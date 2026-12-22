-- Annule 0006_seconde_barriere : la table des tâches redevient la table `todos`, sans vue.
DROP VIEW todos;
DROP VIEW mon_contexte;
DROP TABLE todo_contexte;
RENAME TABLE todos_lignes TO todos;
