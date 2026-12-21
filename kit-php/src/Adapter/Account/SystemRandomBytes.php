<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Account;

use TodoApp\Domain\Account\RandomBytes;

final class SystemRandomBytes implements RandomBytes
{
    public function bytes(int $n): string
    {
        return random_bytes($n);
    }
}
