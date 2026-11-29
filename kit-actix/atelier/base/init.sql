-- Deux bases, deux logins : la base métier et le coffre des clés enveloppées (ADR-002).
-- Mots de passe de développement : l'atelier ne sort jamais du poste (ports en 127.0.0.1).
CREATE ROLE kit_actix_app LOGIN PASSWORD 'kit_actix_app';
CREATE DATABASE kit_actix_app OWNER kit_actix_app;
CREATE ROLE kit_actix_cles LOGIN PASSWORD 'kit_actix_cles';
CREATE DATABASE kit_actix_cles OWNER kit_actix_cles;
