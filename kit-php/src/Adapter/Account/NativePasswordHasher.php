<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Account;

use TodoApp\Domain\Account\PasswordHasher;

/**
 * Hacheur sans Composer, AU MÊME FORMAT que le hacheur Symfony du kit (Kernel, `argon2id`) :
 * Argon2id, 19 456 Kio, 2 passes, 1 fil (mêmes réglages que kit-fastapi, foyer#48). Il vérifie
 * encore les anciens hachages bcrypt (coût 13, même pré-hachage SHA-512 que Symfony au-delà de
 * 72 octets ou sur un octet nul) : ils sont rehachés en Argon2id à la connexion suivante
 * (`needsRehash`, AccountUserProvider::upgradePassword). Un compte créé par `bin/account.php`
 * se connecte par l'adaptateur API Platform, et inversement (gate `integration`).
 */
final class NativePasswordHasher implements PasswordHasher
{
    /** Réglages Argon2id, identiques à ceux du hacheur Symfony du kit (Kernel). */
    public const ARGON2ID = ['memory_cost' => 19456, 'time_cost' => 2, 'threads' => 1];
    private const MAX_LENGTH = 4096;

    public function hash(#[\SensitiveParameter] string $plainPassword): string
    {
        if (strlen($plainPassword) > self::MAX_LENGTH) {
            throw new \InvalidArgumentException('Mot de passe trop long.');
        }

        if (!defined('PASSWORD_ARGON2ID')) {
            // Échec fermé : jamais de repli silencieux vers un algorithme plus faible.
            throw new \RuntimeException('PHP sans Argon2id (libargon2 ou ext-sodium requis) : hachage refusé.');
        }

        return password_hash($plainPassword, PASSWORD_ARGON2ID, self::ARGON2ID);
    }

    /** Vrai pour un ancien hachage (bcrypt) ou des réglages Argon2id plus faibles : à rehacher. */
    public function needsRehash(string $hash): bool
    {
        return defined('PASSWORD_ARGON2ID') && password_needs_rehash($hash, PASSWORD_ARGON2ID, self::ARGON2ID);
    }

    public function verify(string $hash, string $plainPassword): bool
    {
        if ($plainPassword === '' || strlen($plainPassword) > self::MAX_LENGTH) {
            return false;
        }
        if (!str_starts_with($hash, '$2')) {
            // Autre algorithme natif (argon2…) : password_verify le reconnaît à son préfixe.
            return password_verify($plainPassword, $hash);
        }

        return password_verify(self::prepare($plainPassword), $hash);
    }

    /** bcrypt tronque à 72 octets et s'arrête au premier octet nul : même parade que Symfony. */
    private static function prepare(string $plainPassword): string
    {
        if (strlen($plainPassword) > 72 || str_contains($plainPassword, "\0")) {
            return base64_encode(hash('sha512', $plainPassword, true));
        }

        return $plainPassword;
    }
}
