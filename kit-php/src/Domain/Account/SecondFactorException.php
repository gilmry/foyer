<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** Code refusé, session partielle absente ou échue : 401, même corps dans tous les cas. */
final class SecondFactorException extends \RuntimeException
{
}
