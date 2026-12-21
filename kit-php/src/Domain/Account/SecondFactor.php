<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** État du second facteur d'un compte : le secret n'y est que chiffré. */
final class SecondFactor
{
    public function __construct(
        public readonly string $accountId,
        public readonly string $secretChiffre,
        public readonly bool $actif,
        public readonly ?int $dernierPas,
        public readonly ?int $enAttenteJusqua,
    ) {
    }
}
