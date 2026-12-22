<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Account;

use PDO;
use TodoApp\Domain\Account\SessionRepository;

/** Sessions vanilla en SQL pur : la table ne contient que des empreintes HMAC-SHA-256. */
final class PdoSessionRepository implements SessionRepository
{
    public function __construct(private readonly PDO $db)
    {
    }

    public function add(string $sessionHash, string $accountId, int $createdAt): void
    {
        $this->db->prepare('INSERT INTO web_sessions (session_hash, account_id, created_at, last_seen_at) VALUES (?, ?, ?, ?)')
            ->execute([$sessionHash, $accountId, $createdAt, $createdAt]);
    }

    public function find(string $sessionHash): ?array
    {
        $s = $this->db->prepare('SELECT account_id, created_at, last_seen_at FROM web_sessions WHERE session_hash = ? LIMIT 1');
        $s->execute([$sessionHash]);
        $row = $s->fetch(PDO::FETCH_ASSOC);

        return $row === false ? null
            : ['accountId' => (string) $row['account_id'], 'createdAt' => (int) $row['created_at'], 'lastSeenAt' => (int) $row['last_seen_at']];
    }

    public function touch(string $sessionHash, int $lastSeenAt): void
    {
        $this->db->prepare('UPDATE web_sessions SET last_seen_at = ? WHERE session_hash = ?')->execute([$lastSeenAt, $sessionHash]);
    }

    public function remove(string $sessionHash): void
    {
        $this->db->prepare('DELETE FROM web_sessions WHERE session_hash = ?')->execute([$sessionHash]);
    }

    public function removeExpired(int $idleBefore, int $createdBefore): void
    {
        $this->db->prepare('DELETE FROM web_sessions WHERE last_seen_at < ? OR created_at < ?')->execute([$idleBefore, $createdBefore]);
    }
}
