-- Annule 0009_identite_deleguee. REFUSÉE tant qu'un compte délégué existe : redescendre le
-- laisserait sans mot de passe ni moyen de connexion. Conduite : repasser l'instance en identité
-- interne n'efface pas ces comptes ; les effacer (account.php erase) ou restaurer la sauvegarde
-- d'avant la montée. Erreur certaine par une table inexistante, lisible dans le journal ; DO ne
-- rend aucun résultat, que PDO::exec laisserait en suspens sur la connexion.
SET @delegues = (SELECT COUNT(*) FROM accounts WHERE external_subject IS NOT NULL);
SET @refus = IF(@delegues > 0, 'DO (SELECT 1 FROM descente_refusee_comptes_delegues)', 'DO 0');
PREPARE refus FROM @refus;
EXECUTE refus;
DEALLOCATE PREPARE refus;
DROP TABLE oidc_requests;
ALTER TABLE accounts DROP CONSTRAINT ck_accounts_interne_ou_delegue;
ALTER TABLE accounts
  DROP INDEX uq_accounts_externe,
  DROP COLUMN external_subject,
  DROP COLUMN external_issuer,
  MODIFY email_index VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  MODIFY password_hash VARCHAR(255) NOT NULL;
