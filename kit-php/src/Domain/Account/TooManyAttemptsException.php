<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** Verrouillage croissant : 429, avec l'attente (`Retry-After`). */
final class TooManyAttemptsException extends \RuntimeException
{
    public function __construct(public readonly int $retryAfter)
    {
        parent::__construct('Trop d\'essais. Réessayez plus tard.');
    }
}
