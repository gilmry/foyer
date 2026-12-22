-- Annule 0008_courriel_protege. REFUSÉE tant qu'un courriel est protégé ou indexé à l'aveugle :
-- redescendre perdrait le seul moyen de retrouver ces comptes. Conduite : repasser l'instance aux
-- anciens standards n'est pas prévu ; restaurer la sauvegarde d'avant la montée.
-- La division par zéro n'arrête pas MySQL : on provoque une erreur certaine (table inexistante
-- nommée pour être lisible dans le journal de bin/migrate.php) ; DO ne rend aucun résultat, que
-- PDO::exec laisserait en suspens sur la connexion.
SET @protegees = (SELECT COUNT(*) FROM accounts WHERE email LIKE 'pp1:%' OR email_index <> email);
SET @refus = IF(@protegees > 0, 'DO (SELECT 1 FROM descente_refusee_courriels_proteges)', 'DO 0');
PREPARE refus FROM @refus;
EXECUTE refus;
DEALLOCATE PREPARE refus;
ALTER TABLE accounts
  MODIFY email VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  ADD UNIQUE KEY uq_accounts_email (email),
  DROP INDEX uq_accounts_email_index,
  DROP COLUMN email_index;
