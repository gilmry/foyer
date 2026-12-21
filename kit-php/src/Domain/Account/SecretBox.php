<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** Chiffre le secret du second facteur au repos, lié à son compte (donnée associée). */
interface SecretBox
{
    public function seal(string $clair, string $accountId): string;

    public function open(string $chiffre, string $accountId): string;
}
