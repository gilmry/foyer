<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/**
 * Compteur d'échecs à verrouillage croissant, par clé (empreinte d'un courriel normalisé) :
 * l'essai est RÉSERVÉ avant toute vérification ; refusé, il ne prolonge pas le verrou.
 */
interface AttemptCounter
{
    /** @return array{accepted:bool,retryAfter:int} `retryAfter` : secondes à attendre si refusé */
    public function reserveFailure(string $key, int $maintenant): array;

    /** Rend l'essai réservé : ce n'était pas un échec, mais rien n'est fini (les échecs restent). */
    public function release(string $key): void;

    /** Connexion complète : les échecs sont oubliés. */
    public function reset(string $key): void;
}
