<?php

declare(strict_types=1);

namespace TodoApp\Http\ApiPlatform\Security;

use Symfony\Component\PasswordHasher\PasswordHasherInterface;
use TodoApp\Domain\Account\PasswordHasher;

/**
 * Hacheur Symfony du kit : une seule implémentation (le port PasswordHasher servi par
 * Services::hasher, NativePasswordHasher), un seul jeu de
 * réglages Argon2id (19 456 Kio, 2 passes, 1 fil, comme kit-fastapi, foyer#48). Le hacheur
 * `argon2id` de Symfony refuse moins de 3 passes : on ne le règle donc pas en double, sinon les
 * deux chemins (API Platform, bin/account.php) divergeraient sur needsRehash.
 */
final class KitPasswordHasher implements PasswordHasherInterface
{
    /** @param PasswordHasher $native le hacheur du kit (Services::hasher, NativePasswordHasher) */
    public function __construct(private readonly PasswordHasher $native)
    {
    }

    public function hash(#[\SensitiveParameter] string $plainPassword): string
    {
        return $this->native->hash($plainPassword);
    }

    public function verify(string $hashedPassword, #[\SensitiveParameter] string $plainPassword): bool
    {
        return $this->native->verify($hashedPassword, $plainPassword);
    }

    public function needsRehash(string $hashedPassword): bool
    {
        return $this->native->needsRehash($hashedPassword);
    }
}
