<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** Un facteur est déjà actif (409), ou aucun enrôlement n'est en attente. */
final class SecondFactorConflictException extends \RuntimeException
{
}
