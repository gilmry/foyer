<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** Port de hachage des mots de passe. */
interface PasswordHasher
{
    public function hash(string $plainPassword): string;

    public function verify(string $hash, string $plainPassword): bool;

    /** Vrai si le hachage est d'un algorithme ou de réglages plus faibles que ceux du kit (rehacher à la connexion). */
    public function needsRehash(string $hash): bool;
}
