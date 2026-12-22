<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/**
 * Port de persistance des sessions de l'adaptateur vanilla en identité déléguée (ADR-005) — ne voit
 * jamais que leur EMPREINTE. Les instants sont en secondes Unix.
 */
interface SessionRepository
{
    public function add(string $sessionHash, string $accountId, int $createdAt): void;

    /** @return array{accountId:string,createdAt:int,lastSeenAt:int}|null */
    public function find(string $sessionHash): ?array;

    public function touch(string $sessionHash, int $lastSeenAt): void;

    public function remove(string $sessionHash): void;

    /** Supprime les sessions inactives depuis $idleBefore ou ouvertes avant $createdBefore. */
    public function removeExpired(int $idleBefore, int $createdBefore): void;
}
