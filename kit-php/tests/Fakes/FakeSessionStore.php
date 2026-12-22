<?php

declare(strict_types=1);

namespace TodoApp\Tests\Fakes;

use TodoApp\Domain\Account\SessionRepository;

/** Sessions en mémoire pour les tests : comme la vraie table, ne voit que des empreintes. */
final class FakeSessionStore implements SessionRepository
{
    /** @var array<string,array{accountId:string,createdAt:int,lastSeenAt:int}> empreinte → ligne */
    public array $sessions = [];

    public function add(string $sessionHash, string $accountId, int $createdAt): void
    {
        $this->sessions[$sessionHash] = ['accountId' => $accountId, 'createdAt' => $createdAt, 'lastSeenAt' => $createdAt];
    }

    public function find(string $sessionHash): ?array
    {
        return $this->sessions[$sessionHash] ?? null;
    }

    public function touch(string $sessionHash, int $lastSeenAt): void
    {
        if (isset($this->sessions[$sessionHash])) {
            $this->sessions[$sessionHash]['lastSeenAt'] = $lastSeenAt;
        }
    }

    public function remove(string $sessionHash): void
    {
        unset($this->sessions[$sessionHash]);
    }

    public function removeExpired(int $idleBefore, int $createdBefore): void
    {
        $this->sessions = array_filter($this->sessions,
            static fn (array $s): bool => $s['lastSeenAt'] >= $idleBefore && $s['createdAt'] >= $createdBefore);
    }
}
