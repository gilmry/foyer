<?php

declare(strict_types=1);

/**
 * Harnais : remet la base à zéro puis pose le schéma PAR L'OUTIL DE MIGRATION du kit (jamais en
 * exécutant un fichier SQL à la main). Joué par le compte des migrations s'il est configuré
 * (ADR-004 : il accorde ensuite au login de l'application ses seuls droits), sinon par le login
 * applicatif, sans privilège hors de sa base. Réservé au harnais local — jamais sur un déploiement.
 */
use TodoApp\Adapter\Migration\Cloisonnement;
use TodoApp\Adapter\Migration\Migrator;
use TodoApp\Config;
use TodoApp\Database;

require __DIR__ . '/../src/bootstrap.php';

// `--coffre` : le coffre de clés (CLES_DB_*, schéma database/cles/), base séparée (ADR-002).
$coffre = in_array('--coffre', $argv, true);
$config = Config::load();
// La base métier se remet à zéro par le compte des migrations (ADR-004), s'il est configuré.
$db = $coffre ? Database::connect(['db' => $config['cles_db']]) : Database::connectMigrations($config);
$db->exec('SET FOREIGN_KEY_CHECKS = 0');
foreach ($db->query('SHOW FULL TABLES')->fetchAll(PDO::FETCH_NUM) as [$table, $type]) {
    $db->exec(($type === 'VIEW' ? 'DROP VIEW `' : 'DROP TABLE `') . str_replace('`', '``', (string) $table) . '`');
}
$db->exec('SET FOREIGN_KEY_CHECKS = 1');

$done = (new Migrator($db, __DIR__ . '/../database/' . ($coffre ? 'cles' : 'migrations/pending')))->up();
if (!$coffre && Database::deuxComptes($config)) {
    Cloisonnement::accorder($db, (string) $config['db']['username'], (string) $config['db_migrations']['app_host']);
}
fwrite(STDOUT, sprintf("[kit] %s remis à zéro, %d migration(s) appliquée(s)\n", $coffre ? 'coffre de clés' : 'base', count($done)));
