<?php

declare(strict_types=1);

namespace TodoApp;

use PDO;

/** Fabrique de connexion PDO vers MySQL ou MariaDB. */
final class Database
{
    /** @param array<string,mixed> $config */
    public static function connect(array $config): PDO
    {
        $db = $config['db'] ?? [];
        $dsn = sprintf(
            'mysql:host=%s;port=%d;dbname=%s;charset=%s',
            $db['host'] ?? 'localhost',
            (int) ($db['port'] ?? 3306),
            $db['database'] ?? '',
            $db['charset'] ?? 'utf8mb4',
        );

        return self::pdo($dsn, (string) ($db['username'] ?? ''), (string) ($db['password'] ?? ''));
    }

    /** Deux comptes de base (ADR-004, point 3) : un compte des migrations est-il configuré ? */
    public static function deuxComptes(array $config): bool
    {
        return (string) ($config['db_migrations']['username'] ?? '') !== '';
    }

    /**
     * Connexion du compte des MIGRATIONS (propriétaire du schéma, DEFINER des vues) ; sans lui, celle
     * de l'application, seule à jouer les migrations.
     *
     * @param array<string,mixed> $config
     */
    public static function connectMigrations(array $config): PDO
    {
        if (!self::deuxComptes($config)) {
            return self::connect($config);
        }
        $config['db']['username'] = $config['db_migrations']['username'];
        $config['db']['password'] = $config['db_migrations']['password'] ?? '';

        return self::connect($config);
    }

    /** Le mot de passe ne figure jamais dans une trace d'exception (SensitiveParameter). */
    private static function pdo(string $dsn, string $user, #[\SensitiveParameter] string $password): PDO
    {
        return new PDO($dsn, $user, $password, [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
            PDO::ATTR_TIMEOUT => 5,
        ]);
    }
}
