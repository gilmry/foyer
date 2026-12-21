<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** Port de persistance des comptes. */
interface AccountRepository
{
    public function findById(string $id): ?Account;

    public function findByEmail(string $email): ?Account;

    /** @throws EmailAlreadyUsedException */
    public function add(Account $account): void;

    /** Supprime le compte (et ses jetons) ; rend vrai s'il existait (droit à l'effacement). */
    public function delete(string $id): bool;

    /**
     * Identifiants des comptes, par ordre croissant, après `$apres` (parcours par lots des outils
     * d'exploitation : `renew-keys --all`, `protect-existing`).
     *
     * @return list<string>
     */
    public function ids(?string $apres, int $taille): array;
}
