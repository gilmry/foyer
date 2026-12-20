<?php

declare(strict_types=1);

namespace TodoApp\Domain\Protection;

/** Une clé de personne telle que le coffre la conserve : son identifiant et sa forme enveloppée. */
final class CleDePersonne
{
    public function __construct(public readonly string $id, public readonly CleEnveloppee $enveloppee)
    {
    }
}
