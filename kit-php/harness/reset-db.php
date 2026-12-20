<?php

declare(strict_types=1);

/**
 * Harnais : remet la base à zéro puis pose le schéma PAR L'OUTIL DE MIGRATION du kit (jamais en
 * exécutant un fichier SQL à la main). Joué avec le login applicatif sans privilège : il n'a de
 * droits que sur sa base, ce qui suffit. Réservé au harnais local — jamais sur un déploiement.
 */
use TodoApp\Adapter\Migration\Migrator;
use TodoApp\Config;
use TodoApp\Database;

require __DIR__ . '/../src/bootstrap.php';

// `--coffre` : le coffre de clés (CLES_DB_*, schéma database/cles/), base séparée (ADR-002).
$coffre = in_array('--coffre', $argv, true);
$config = Config::load();
$db = Database::connect($coffre ? ['db' => $config['cles_db']] : $config);
$db->exec('SET FOREIGN_KEY_CHECKS = 0');
foreach ($db->query('SHOW TABLES')->fetchAll(PDO::FETCH_COLUMN) as $table) {
    $db->exec('DROP TABLE `' . str_replace('`', '``', (string) $table) . '`');
}
$db->exec('SET FOREIGN_KEY_CHECKS = 1');

$done = (new Migrator($db, __DIR__ . '/../database/' . ($coffre ? 'cles' : 'migrations/pending')))->up();
fwrite(STDOUT, sprintf("[kit] %s remis à zéro, %d migration(s) appliquée(s)\n", $coffre ? 'coffre de clés' : 'base', count($done)));
