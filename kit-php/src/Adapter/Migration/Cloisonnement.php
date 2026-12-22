<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Migration;

use PDO;

/**
 * Seconde barrière, deux comptes de base (ADR-004 du kit, point 3) : joué par le compte des
 * migrations après `up`, il accorde au compte de l'application `SELECT, INSERT, UPDATE, DELETE` sur
 * chaque vue et sur chaque table SANS propriétaire de ligne (comptes, jetons, compteurs, second
 * facteur), et sur rien d'autre : ni les tables à `owner_id` (privées derrière leur vue), ni
 * `schema_migrations`. Le compte des migrations doit détenir `GRANT OPTION` sur sa base.
 */
final class Cloisonnement
{
    private const DROITS = 'SELECT, INSERT, UPDATE, DELETE';
    private const COMPTE = '/^[A-Za-z0-9_]{1,80}$/';
    private const HOTE = '/^[A-Za-z0-9_.%-]{1,255}$/';

    /** @return list<string> les objets accordés, dans l'ordre */
    public static function accorder(PDO $migrations, string $utilisateur, string $hote): array
    {
        // GRANT ne prend pas de paramètres liés : identifiants et compte sont VÉRIFIÉS ici, puis
        // cités (acceptation SAST, harness/sast/TRIAGE.md). Le compte et l'hôte viennent de la
        // configuration de l'instance ; les objets, du catalogue de la base.
        if (!preg_match(self::COMPTE, $utilisateur) || !preg_match(self::HOTE, $hote)) {
            throw new \InvalidArgumentException('compte de l\'application invalide pour GRANT (lettres, chiffres, _ ; hôte : %, ., -)');
        }
        $base = (string) $migrations->query('SELECT DATABASE()')->fetchColumn();
        $privees = $migrations->query(
            "SELECT c.TABLE_NAME FROM information_schema.COLUMNS c JOIN information_schema.TABLES t
               ON t.TABLE_SCHEMA = c.TABLE_SCHEMA AND t.TABLE_NAME = c.TABLE_NAME
             WHERE c.TABLE_SCHEMA = DATABASE() AND c.COLUMN_NAME = 'owner_id' AND t.TABLE_TYPE = 'BASE TABLE'"
        )->fetchAll(PDO::FETCH_COLUMN);
        $objets = $migrations->query(
            'SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() ORDER BY TABLE_NAME'
        )->fetchAll(PDO::FETCH_COLUMN);
        $accordes = [];
        foreach ($objets as $objet) {
            $objet = (string) $objet;
            if ($objet === Migrator::TABLE || in_array($objet, $privees, true)) {
                continue;
            }
            if (!preg_match(self::COMPTE, $objet) || !preg_match(self::COMPTE, $base)) {
                throw new \RuntimeException('nom d\'objet inattendu dans le catalogue : ' . $objet);
            }
            $migrations->exec(sprintf('GRANT %s ON %s.%s TO %s@%s', self::DROITS, self::id($base), self::id($objet),
                $migrations->quote($utilisateur), $migrations->quote($hote)));
            $accordes[] = $objet;
        }

        return $accordes;
    }

    /**
     * Retire les contextes de connexion périmés (posés il y a plus de cinq minutes, que la vue
     * ignore déjà) : un processus tué entre la pose et le retrait n'en laisse pas s'accumuler.
     * Joué par `bin/migrate.php up`, donc à chaque déploiement. Rend le nombre de lignes retirées.
     */
    public static function purgerContextes(PDO $migrations): int
    {
        $existe = (int) $migrations->query("SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'todo_contexte' AND TABLE_TYPE = 'BASE TABLE'")->fetchColumn();

        return $existe === 1 ? (int) $migrations->exec('DELETE FROM todo_contexte WHERE pose_a < UNIX_TIMESTAMP() - 300') : 0;
    }

    private static function id(string $nom): string
    {
        return '`' . str_replace('`', '``', $nom) . '`';
    }
}
