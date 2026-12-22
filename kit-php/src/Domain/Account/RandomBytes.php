<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** Aléa du système (secret du second facteur, codes de récupération, sessions partielles). */
interface RandomBytes
{
    public function bytes(int $n): string;
}
