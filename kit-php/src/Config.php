<?php

declare(strict_types=1);

namespace TodoApp;

use RuntimeException;

/**
 * Configuration de l'instance. Trois couches, de la plus faible à la plus forte :
 *
 *   1. les défauts ci-dessous (sûrs : inscription fermée) ;
 *   2. le FICHIER de configuration, hors de public/, droits 600, jamais versionné :
 *      `src/config.php` (sur un hébergeur : un lien vers le fichier de l'instance, écrit une fois
 *      par deploiement/alwaysdata/deployer.sh), ou le chemin donné par KIT_CONFIG ;
 *   3. les VARIABLES D'ENVIRONNEMENT, prioritaires : c'est par elles que le harnais choisit
 *      l'adaptateur HTTP et la persistance sans écrire de fichier.
 *
 * Sur un hébergeur infogéré on ne maîtrise pas l'environnement du PHP servi par Apache : c'est
 * donc le fichier qui y fait foi (question ouverte 1 de l'issue #34).
 */
final class Config
{
    public const HTTP = ['apiplatform', 'vanilla'];
    public const PERSISTENCE = ['cqrs', 'doctrine'];
    public const REGISTRATION = ['open', 'closed'];
    /** Identité : `interne` (mot de passe + second facteur du kit) ou `oidc` (déléguée, ADR-005). */
    public const IDENTITE = ['interne', 'oidc'];

    /** @return array<string,mixed> */
    public static function load(?string $root = null): array
    {
        $root ??= dirname(__DIR__);
        $config = [
            // API Platform / Symfony est l'adaptateur HTTP de référence.
            'http' => 'apiplatform',
            'persistence' => 'cqrs',
            'db' => [
                'host' => 'localhost',
                'port' => 3306,
                'database' => 'todo',
                'username' => 'todo',
                'password' => '',
                'charset' => 'utf8mb4',
            ],
            // Secret de l'instance : noyau Symfony et clé des empreintes de jetons (TokenFingerprint). Aucun
            // défaut. Sans lui (32 caractères au moins), aucun des deux adaptateurs ne sert l'API.
            'secret' => '',
            // Adresse publique (https://…) : fixe l'origine admise (CSRF), le drapeau Secure du
            // cookie de session et l'émission de HSTS. Vide = harnais local.
            'public_url' => '',
            'registration' => 'closed',
            // État de l'instance (journaux, sessions, compteurs) : survit aux changements de version.
            'var_dir' => $root . '/var',
            'log_level' => 'notice',
            // Essais de connexion par adresse IP et par minute, tous comptes confondus (0 = pas de
            // plafond par adresse). Le plafond par compte (5 par minute) ne se règle pas.
            'login_ip_limit' => 50,
            // Sessions : durée d'inactivité et durée de vie maximales, en secondes.
            'session_idle' => 7200,
            'session_max' => 43200,
            // Second facteur (ADR-003) : `exige` (défaut), `facultatif` ou `suspendu` (incident).
            'second_factor' => 'exige',
            // Clé d'instance du second facteur (ADR-003, point 3) : 64 caractères hexadécimaux, aucun
            // défaut ; exigée hors `suspendu`. Anciennes clés encore lues après rotation (virgules).
            'mfa_key' => '',
            'mfa_key_anciennes' => '',
            // Identité (ADR-005) : `interne` (défaut) ou `oidc`, déléguée à un fournisseur OpenID
            // Connect (code d'autorisation + PKCE). En `oidc` : ni connexion par mot de passe, ni
            // inscription, ni second facteur du kit (celui du fournisseur fait foi) ; adaptateur
            // apiplatform seulement (vanilla ne sert que le jeton porteur).
            'identite' => 'interne',
            'oidc' => [
                'issuer' => '',
                'client_id' => '',
                'client_secret' => '',
                'redirect_uri' => '',
                // Base de l'émetteur vue par le serveur (réseau interne), si elle diffère de l'émetteur public.
                'issuer_interne' => '',
            ],
            // Protection par personne (ADR-002) : `clair` (anciens standards) ou `par-personne`.
            'protection' => [
                'mode' => 'clair',
                'chiffrement' => '',
                'openbao_addr' => '',
                'openbao_cle' => 'kit-php',
                'openbao_jeton' => '',
                'openbao_role_id' => '',
                'openbao_secret_id' => '',
            ],
            // Seconde barrière (ADR-004) : compte de base des MIGRATIONS, propriétaire du schéma et
            // DEFINER des vues. Absent : un seul compte (celui de `db`) joue les migrations et sert
            // l'application, la vue filtre toujours, mais ce compte peut lire la table privée.
            // Présent : bin/migrate.php accorde au compte de `db` les seuls droits dont il a besoin.
            'db_migrations' => [
                'username' => '',
                'password' => '',
                // Hôte du compte de l'application dans les GRANT (`'<utilisateur>'@'<hôte>'`).
                'app_host' => '%',
            ],
            // Coffre de clés : base SÉPARÉE de la base métier (ADR-002, point 2).
            'cles_db' => [
                'host' => '',
                'port' => 3306,
                'database' => '',
                'username' => '',
                'password' => '',
                'charset' => 'utf8mb4',
            ],
        ];

        $file = self::env('KIT_CONFIG') ?? (is_file($root . '/src/config.php') ? $root . '/src/config.php' : null);
        if ($file !== null) {
            $fromFile = require $file;
            if (!is_array($fromFile)) {
                throw new RuntimeException('Le fichier de configuration doit renvoyer un tableau.');
            }
            $config = array_replace_recursive($config, $fromFile);
        }

        // Clé de configuration ← variable d'environnement (prioritaire).
        $env = [
            ['http', 'TODO_HTTP'], ['persistence', 'TODO_PERSISTENCE'], ['secret', 'KIT_SECRET'],
            ['public_url', 'KIT_PUBLIC_URL'], ['registration', 'KIT_REGISTRATION'],
            ['var_dir', 'KIT_VAR_DIR'], ['log_level', 'KIT_LOG_LEVEL'], ['login_ip_limit', 'KIT_LOGIN_IP_LIMIT'],
            ['session_idle', 'KIT_SESSION_IDLE'], ['session_max', 'KIT_SESSION_MAX'],
            ['second_factor', 'KIT_SECOND_FACTEUR'], ['mfa_key', 'TODO_MFA_KEY'],
            ['mfa_key_anciennes', 'TODO_MFA_KEY_ANCIENNES'], ['identite', 'TODO_IDENTITE'],
        ];
        foreach ($env as [$key, $name]) {
            $config[$key] = self::env($name) ?? $config[$key];
        }
        $dbEnv = ['host' => 'DB_HOST', 'port' => 'DB_PORT', 'database' => 'DB_NAME', 'username' => 'DB_USER', 'password' => 'DB_PASSWORD'];
        foreach ($dbEnv as $key => $name) {
            $config['db'][$key] = self::env($name) ?? $config['db'][$key];
        }
        $config['db']['port'] = (int) $config['db']['port'];
        $protectionEnv = [
            'mode' => 'TODO_PROTECTION', 'chiffrement' => 'CHIFFREMENT', 'openbao_addr' => 'OPENBAO_ADDR',
            'openbao_cle' => 'OPENBAO_CLE', 'openbao_jeton' => 'OPENBAO_JETON',
            'openbao_role_id' => 'OPENBAO_ROLE_ID', 'openbao_secret_id' => 'OPENBAO_SECRET_ID',
        ];
        foreach ($protectionEnv as $key => $name) {
            $config['protection'][$key] = self::env($name) ?? $config['protection'][$key];
        }
        $clesEnv = ['host' => 'CLES_DB_HOST', 'port' => 'CLES_DB_PORT', 'database' => 'CLES_DB_NAME', 'username' => 'CLES_DB_USER', 'password' => 'CLES_DB_PASSWORD'];
        foreach ($clesEnv as $key => $name) {
            $config['cles_db'][$key] = self::env($name) ?? $config['cles_db'][$key];
        }
        $config['cles_db']['port'] = (int) $config['cles_db']['port'];
        foreach (['username' => 'DB_MIGRATIONS_USER', 'password' => 'DB_MIGRATIONS_PASSWORD'] as $key => $name) {
            $config['db_migrations'][$key] = self::env($name) ?? $config['db_migrations'][$key];
        }
        $oidcEnv = ['issuer' => 'OIDC_ISSUER', 'client_id' => 'OIDC_CLIENT_ID', 'client_secret' => 'OIDC_CLIENT_SECRET',
            'redirect_uri' => 'OIDC_REDIRECT_URI', 'issuer_interne' => 'OIDC_ISSUER_INTERNE'];
        foreach ($oidcEnv as $key => $name) {
            $config['oidc'][$key] = self::env($name) ?? $config['oidc'][$key];
        }
        foreach (['issuer', 'issuer_interne'] as $key) {
            $config['oidc'][$key] = rtrim((string) $config['oidc'][$key], '/');
        }
        foreach (['login_ip_limit', 'session_idle', 'session_max'] as $key) {
            $config[$key] = max(0, (int) $config[$key]);
        }
        $config['public_url'] = rtrim((string) $config['public_url'], '/');

        foreach (['http' => self::HTTP, 'persistence' => self::PERSISTENCE, 'registration' => self::REGISTRATION,
            'second_factor' => \TodoApp\Domain\Account\SecondFactorRules::MODES, 'identite' => self::IDENTITE] as $key => $allowed) {
            if (!in_array($config[$key], $allowed, true)) {
                throw new RuntimeException(sprintf('Configuration : « %s » doit valoir %s.', $key, implode(' ou ', $allowed)));
            }
        }
        if ($config['identite'] === 'oidc') {
            self::validerOidc($config);
            // Pas d'inscription locale : le compte naît chez le fournisseur.
            $config['registration'] = 'closed';
        }

        // Nom de la version servie : celui du dossier quand le kit est déployé sous versions/<nom>.
        $config['version'] = basename(dirname($root)) === 'versions' ? basename($root) : 'dev';
        $config['root'] = $root;

        return $config;
    }

    /**
     * Identité déléguée : échec fermé sur une configuration incomplète ou en clair hors du harnais.
     *
     * @param array<string,mixed> $config
     */
    private static function validerOidc(array $config): void
    {
        if ($config['http'] !== 'apiplatform') {
            throw new RuntimeException('Configuration : l\'identité déléguée (TODO_IDENTITE=oidc) n\'est servie que par l\'adaptateur apiplatform ; vanilla ne sert que le jeton porteur (ADR-005).');
        }
        foreach (['issuer' => 'OIDC_ISSUER', 'client_id' => 'OIDC_CLIENT_ID', 'client_secret' => 'OIDC_CLIENT_SECRET', 'redirect_uri' => 'OIDC_REDIRECT_URI'] as $key => $name) {
            if ((string) $config['oidc'][$key] === '') {
                throw new RuntimeException(sprintf('Configuration : identité déléguée sans %s.', $name));
            }
        }
        foreach (['issuer' => 'OIDC_ISSUER', 'redirect_uri' => 'OIDC_REDIRECT_URI'] as $key => $name) {
            $url = (string) $config['oidc'][$key];
            if (!preg_match('#^https?://[^/?\#]+#', $url) || (self::isHttps($config) && !str_starts_with($url, 'https://'))) {
                throw new RuntimeException(sprintf('Configuration : %s doit être une adresse https (http seulement pour le harnais local, sans adresse publique).', $name));
            }
        }
    }

    /** L'adresse publique est-elle en https ? Décide de Secure et de HSTS, sans regarder la requête. */
    public static function isHttps(array $config): bool
    {
        return str_starts_with((string) $config['public_url'], 'https://');
    }

    private static function env(string $name): ?string
    {
        $value = getenv($name);

        return $value === false || $value === '' ? null : $value;
    }
}
