-- Le login applicatif SANS PRIVILÈGE et sa base, comme sur une base gérée (harness/ensure-images.sh).
-- Mot de passe de développement : l'atelier ne sort jamais du poste (aucun port de la base publié).
CREATE ROLE kit_fastapi_app LOGIN PASSWORD 'kit_fastapi_app' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE DATABASE kit_fastapi_app OWNER kit_fastapi_app;
