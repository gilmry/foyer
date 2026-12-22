<?php

declare(strict_types=1);

namespace TodoApp\Application\Account;

use TodoApp\Domain\Account\SessionRepository;

/** Cas d'usage : fermer une session vanilla (déconnexion) ; sans effet sur une valeur inconnue. */
final class FermerSession
{
    public function __construct(
        private readonly SessionRepository $sessions,
        private readonly TokenFingerprint $fingerprint,
    ) {
    }

    public function execute(?string $valeur): void
    {
        if ($valeur !== null && str_starts_with($valeur, OuvrirSession::PREFIX) && strlen($valeur) <= 256) {
            $this->sessions->remove($this->fingerprint->of($valeur));
        }
    }
}
