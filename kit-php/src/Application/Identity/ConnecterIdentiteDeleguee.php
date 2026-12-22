<?php

declare(strict_types=1);

namespace TodoApp\Application\Identity;

use TodoApp\Domain\Account\Account;
use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Account\EmailAlreadyUsedException;
use TodoApp\Domain\Identity\ExternalIdentity;
use TodoApp\Domain\Todo\Clock;
use TodoApp\Domain\Todo\IdGenerator;

/**
 * Cas d'usage : rattacher une identité déléguée vérifiée à SON compte, désigné par (émetteur,
 * sujet), ou le créer à la première connexion. Jamais par le courriel : un compte interne au même
 * courriel reste distinct (ADR-005 du kit). Le compte délégué n'a ni mot de passe ni index de
 * courriel : il ne s'ouvre que par le fournisseur.
 */
final class ConnecterIdentiteDeleguee
{
    public function __construct(
        private readonly AccountRepository $accounts,
        private readonly Clock $clock,
        private readonly IdGenerator $ids,
    ) {
    }

    public function execute(ExternalIdentity $identite): Account
    {
        $compte = $this->accounts->findByExternal($identite->issuer, $identite->subject);
        if ($compte !== null) {
            return $compte;
        }
        try {
            $compte = new Account($this->ids->uuid(), $identite->email, '', $this->clock->now());
            $this->accounts->addDelegated($compte, $identite->issuer, $identite->subject);

            return $compte;
        } catch (EmailAlreadyUsedException) {
            // Deux retours simultanés du même sujet : le second retrouve le compte du premier.
            return $this->accounts->findByExternal($identite->issuer, $identite->subject) ?? throw new EmailAlreadyUsedException();
        }
    }
}
