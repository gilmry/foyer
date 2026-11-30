-- Le login applicatif SANS PRIVILÈGE et sa base, comme sur un hébergeur infogéré : droits sur sa
-- base seulement (harness/ensure-images.sh). Mot de passe de développement : l'atelier ne sort
-- jamais du poste (aucun port de la base publié).
CREATE DATABASE IF NOT EXISTS todo CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'kit_php_app'@'%' IDENTIFIED BY 'kit_php_app';
GRANT ALL PRIVILEGES ON todo.* TO 'kit_php_app'@'%';
