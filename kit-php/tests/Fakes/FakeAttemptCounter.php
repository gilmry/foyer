<?php

declare(strict_types=1);

namespace TodoApp\Tests\Fakes;

use TodoApp\Domain\Account\AttemptCounter;
use TodoApp\Domain\Account\SecondFactorRules;

/** Compteur d'échecs à verrouillage croissant, en mémoire (même règle que PdoAttemptLimiter). */
final class FakeAttemptCounter implements AttemptCounter
{
    /** @var array<string,list<int>> */
    public array $echecs = [];

    public function reserveFailure(string $key, int $maintenant): array
    {
        $echecs = array_values(array_filter($this->echecs[$key] ?? [], static fn (int $t): bool => $t > $maintenant - SecondFactorRules::MEMOIRE_ECHECS));
        $attente = $echecs === [] ? 0 : max($echecs) + SecondFactorRules::dureeVerrou(count($echecs)) - $maintenant;
        if ($attente > 0 && count($echecs) >= SecondFactorRules::SEUIL_VERROU) {
            $this->echecs[$key] = $echecs;

            return ['accepted' => false, 'retryAfter' => $attente];
        }
        $echecs[] = $maintenant;
        $this->echecs[$key] = $echecs;

        return ['accepted' => true, 'retryAfter' => 0];
    }

    public function release(string $key): void
    {
        array_pop($this->echecs[$key]);
    }

    public function reset(string $key): void
    {
        unset($this->echecs[$key]);
    }
}
