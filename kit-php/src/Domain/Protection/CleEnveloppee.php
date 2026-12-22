<?php

declare(strict_types=1);

namespace TodoApp\Domain\Protection;

/** Clé de données enveloppée par la clé maîtresse : la seule forme sous laquelle elle est conservée. */
final class CleEnveloppee
{
    public function __construct(public readonly string $valeur)
    {
    }

    /**
     * Version de la clé maîtresse qui l'a enveloppée (`vault:vN:…` d'OpenBao) ; `null` pour une
     * variante sans versions.
     */
    public function versionMaitresse(): ?int
    {
        return preg_match('/^vault:v([1-9]\d{0,8}):/', $this->valeur, $m) === 1 ? (int) $m[1] : null;
    }
}
