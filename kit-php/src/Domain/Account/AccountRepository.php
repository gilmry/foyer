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

    /** Compte délégué désigné par (émetteur, sujet) du fournisseur d'identité ; jamais par son courriel. */
    public function findByExternal(string $issuer, string $subject): ?Account;

    /**
     * Crée un compte délégué : ni mot de passe, ni index de courriel (introuvable par findByEmail).
     *
     * @throws EmailAlreadyUsedException si (émetteur, sujet) est déjà pris (retours simultanés)
     */
    public function addDelegated(Account $account, string $issuer, string $subject): void;

    /** Supprime le compte (et ses jetons) ; rend vrai s'il existait (droit à l'effacement). */
    public function delete(string $id): bool;

    /**
     * Réécrit le courriel du compte sous la clé ACTIVE de sa personne, avec son index aveugle
     * (renouvellement des clés ; `$seulementClair` : rétrofit, seulement s'il est encore en clair).
     * Sans protection, ou clé détruite : rien. Vrai si réécrit.
     */
    public function reecrireCourriel(string $id, bool $seulementClair = false): bool;

    /** Révoque les sessions ouvertes avant $instant (secondes Unix), qui doivent se rouvrir. */
    public function revoquerSessions(string $id, int $instant): void;

    /**
     * Remplace le hachage du mot de passe (rehachage à la connexion, Argon2id), SEULEMENT s'il vaut
     * encore $ancien : un mot de passe changé entre-temps n'est jamais écrasé. Vrai si remplacé.
     */
    public function changerHachage(string $id, string $ancien, string $nouveau): bool;

    /**
     * Identifiants des comptes, par ordre croissant, après `$apres` (parcours par lots des outils
     * d'exploitation : `renew-keys --all`, `protect-existing`).
     *
     * @return list<string>
     */
    public function ids(?string $apres, int $taille): array;
}
