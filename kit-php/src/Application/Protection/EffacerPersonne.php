<?php

declare(strict_types=1);

namespace TodoApp\Application\Protection;

use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Protection\CoffreDeCles;
use TodoApp\Domain\Todo\TodoRepository;

/**
 * Droit à l'effacement (ADR-002, point 5). D'ABORD les clés de la personne : c'est leur destruction
 * qui rend ses données illisibles partout, sauvegardes comprises. PUIS ses tâches et son compte
 * (ses jetons partent avec lui). Si le second temps échoue, le premier tient : ce qui reste est
 * déjà illisible, et l'effacement se rejoue.
 */
final class EffacerPersonne
{
    /** Durée de conservation du journal des destructions, par défaut (un an). */
    public const RETENTION_JOURNAL_S = 365 * 24 * 3600;

    public function __construct(
        private readonly AccountRepository $accounts,
        private readonly TodoRepository $todos,
        private readonly Protecteur $protecteur,
        private readonly int $retentionS = self::RETENTION_JOURNAL_S,
    ) {
    }

    /** @return array{cles:int,taches:int,compte:bool} */
    public function execute(string $personne): array
    {
        $cles = $this->protecteur->detruireTout($personne, CoffreDeCles::MOTIF_EFFACEMENT, $this->retentionS);
        $taches = $this->todos->deleteAllOf($personne);
        $compte = $this->accounts->delete($personne);

        return ['cles' => $cles, 'taches' => $taches, 'compte' => $compte];
    }
}
