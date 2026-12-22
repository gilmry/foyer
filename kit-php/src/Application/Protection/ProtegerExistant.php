<?php

declare(strict_types=1);

namespace TodoApp\Application\Protection;

use TodoApp\Domain\Account\AccountRepository;

/**
 * Rétrofit sans arrêt (ADR-002, point 4, `protect-existing`) : une instance passée aux nouveaux
 * standards protège en masse les valeurs claires héritées, personne par personne, par lots.
 * Le courriel du compte aussi : chiffré sous la clé de la personne, indexé à l'aveugle (point 11).
 * Rejouable : une valeur déjà protégée n'est pas réécrite.
 */
final class ProtegerExistant
{
    public function __construct(
        private readonly AccountRepository $accounts,
        private readonly ProtectedTodoRepository $todos,
        private readonly Protecteur $protecteur,
    ) {
    }

    /** @return array{personnes:int,taches:int,courriels:int} */
    public function execute(): array
    {
        if (!$this->protecteur->actif()) {
            throw new \LogicException('protect-existing exige TODO_PROTECTION=par-personne.');
        }
        $bilan = ['personnes' => 0, 'taches' => 0, 'courriels' => 0];
        $apres = null;
        while (($lot = $this->accounts->ids($apres, ProtectedTodoRepository::LOT)) !== []) {
            foreach ($lot as $personne) {
                $apres = $personne;
                $bilan['personnes']++;
                $bilan['taches'] += $this->todos->reecrire($personne, true);
                $bilan['courriels'] += $this->accounts->reecrireCourriel($personne, true) ? 1 : 0;
            }
        }

        return $bilan;
    }
}
