<?php

declare(strict_types=1);

namespace TodoApp\Application\Protection;

use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Protection\CoffreDeCles;

/**
 * Clés de personne exposées (ADR-002, point 6.3, `renew-keys`) : pour chaque personne, une
 * nouvelle clé, ses données réécrites dessous, PUIS ses anciennes clés détruites (motif
 * `compromission`, journalisées sans donnée personnelle). Une interruption avant la destruction
 * laisse l'ancienne clé lisible : rien n'est perdu, le renouvellement se rejoue.
 */
final class RenouvelerCles
{
    public function __construct(
        private readonly ProtectedTodoRepository $todos,
        private readonly AccountRepository $accounts,
        private readonly Protecteur $protecteur,
        private readonly int $retentionS = EffacerPersonne::RETENTION_JOURNAL_S,
    ) {
    }

    /** @return array{taches:int,detruites:int} */
    public function execute(string $personne): array
    {
        $nouvelle = $this->protecteur->renouveler($personne);
        $taches = $this->todos->reecrire($personne);
        // Le courriel aussi, AVANT la destruction : sous l'ancienne clé seule, le compte disparaîtrait.
        $this->accounts->reecrireCourriel($personne);
        $detruites = $this->protecteur->detruireAnciennes($personne, $nouvelle, CoffreDeCles::MOTIF_COMPROMISSION, $this->retentionS);

        return ['taches' => $taches, 'detruites' => $detruites];
    }
}
