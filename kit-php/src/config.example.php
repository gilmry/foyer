<?php

declare(strict_types=1);

/**
 * Gabarit de configuration. Copier en `config.php` (hors dépôt, cf. .gitignore), droits 600, et
 * renseigner les valeurs réelles. Aucun secret réel ne doit figurer ici (gate plancher G1).
 * Sur un hébergeur, ce fichier est écrit UNE fois par deploiement/alwaysdata/deployer.sh, sur le
 * serveur ; `src/config.php` de chaque version est un lien vers lui.
 * Les variables d'environnement (TODO_HTTP, TODO_PERSISTENCE, DB_*, KIT_*) restent prioritaires :
 * voir src/Config.php.
 */
return [
    // Adaptateur HTTP : `apiplatform` (référence) ou `vanilla`.
    'http' => 'apiplatform',
    // Persistance : `cqrs` (SQL pur) ou `doctrine` (ORM).
    'persistence' => 'cqrs',
    'db' => [
        'host' => 'localhost',
        'port' => 3306,
        'database' => 'todo',
        'username' => 'todo',
        // Lire le mot de passe dans un fichier à droits 600 HORS du dépôt et hors de src/ (tout src/
        // part au déploiement) plutôt que de l'écrire ici :
        // 'password' => trim((string) file_get_contents('/home/<compte>/<instance>/.dbpass')),
        'password' => '',
        'charset' => 'utf8mb4',
    ],
    // Seconde barrière (ADR-004), facultatif : compte des MIGRATIONS, propriétaire du schéma. Ne le
    // poser que pour `php bin/migrate.php` (par DB_MIGRATIONS_USER et DB_MIGRATIONS_PASSWORD), jamais
    // dans la configuration lue par le serveur web. Vide : un seul compte.
    // 'db_migrations' => ['username' => '', 'password' => '', 'app_host' => '%'],
    // Secret de l'instance (noyau Symfony, clé des empreintes de jetons) : `openssl rand -hex 32`,
    // tiré sur le serveur. Le changer révoque tous les jetons porteurs. Jamais de valeur ici.
    'secret' => '',
    // Adresse publique du site, par exemple https://<adresse>. Vide en local.
    'public_url' => '',
    // Inscription par l'API : `closed` en production (comptes créés par `php bin/account.php create`).
    'registration' => 'closed',
    // Second facteur (ADR-003) : `exige` (défaut), `facultatif` ou `suspendu` (incident seulement).
    'second_factor' => 'exige',
    // Clé d'instance du second facteur (secret TOTP chiffré) : `openssl rand -hex 32`, tirée sur le
    // serveur, lue dans un fichier à droits 600 hors du dépôt. La perdre ferme tous les seconds
    // facteurs. Rotation : la nouvelle ici, l'ancienne dans 'mfa_key_anciennes' (virgules).
    // 'mfa_key' => trim((string) file_get_contents('/home/<compte>/<instance>/.mfakey')),
    'mfa_key' => '',
    'mfa_key_anciennes' => '',
    // Journaux, sessions, compteurs : un dossier de l'instance, hors de public/.
    // 'var_dir' => '/home/<compte>/<instance>/var',
    'log_level' => 'notice',
    // Essais de connexion par adresse IP et par minute (0 = pas de plafond par adresse). À régler si
    // PHP ne voit qu'une seule adresse derrière le frontal de l'hébergeur.
    'login_ip_limit' => 50,
    // Sessions : inactivité et durée de vie maximales, en secondes (contrôlées à chaque requête).
    'session_idle' => 7200,
    'session_max' => 43200,
];
