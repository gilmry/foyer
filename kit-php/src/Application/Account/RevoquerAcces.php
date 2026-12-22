<?php

declare(strict_types=1);

namespace TodoApp\Application\Account;

use TodoApp\Domain\Account\AccessTokenRepository;
use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Todo\Clock;

/**
 * Cas d'usage (opérateur) : révoquer TOUS les accès en cours d'un compte, jetons porteurs et
 * sessions, comme kit-fastapi et kit-actix à la remise à zéro du second facteur (ADR-003). Un
 * facteur perdu peut avoir été volé : ce qu'il a ouvert ne doit pas lui survivre.
 * Rend le nombre de jetons supprimés.
 */
final class RevoquerAcces
{
    public function __construct(
        private readonly AccessTokenRepository $tokens,
        private readonly AccountRepository $accounts,
        private readonly Clock $clock,
    ) {
    }

    public function execute(string $accountId): int
    {
        $this->accounts->revoquerSessions($accountId, $this->clock->now()->getTimestamp());

        return $this->tokens->removeAllFor($accountId);
    }
}
