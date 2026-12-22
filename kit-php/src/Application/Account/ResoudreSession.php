<?php

declare(strict_types=1);

namespace TodoApp\Application\Account;

use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Domain\Account\SessionRepository;
use TodoApp\Domain\Todo\Clock;

/**
 * Cas d'usage : retrouver le compte d'une session vanilla (SEC-K51). Refusée, et supprimée, si elle
 * est inactive depuis `session_idle`, ouverte depuis `session_max`, ouverte avant la révocation des
 * sessions du compte (SEC-K48), ou si le compte ne se lit plus (effacé, clé détruite : SEC-K49).
 * `$recente` exige en plus une session de moins de cinq minutes : l'émission d'un jeton porteur
 * (ADR-003), comme apiplatform.
 */
final class ResoudreSession
{
    public function __construct(
        private readonly SessionRepository $sessions,
        private readonly AccountRepository $accounts,
        private readonly Clock $clock,
        private readonly TokenFingerprint $fingerprint,
        private readonly int $inactivite,
        private readonly int $duree,
    ) {
    }

    public function execute(?string $valeur, bool $recente = false): ?string
    {
        if ($valeur === null || !str_starts_with($valeur, OuvrirSession::PREFIX) || strlen($valeur) > 256) {
            return null;
        }
        $empreinte = $this->fingerprint->of($valeur);
        $session = $this->sessions->find($empreinte);
        if ($session === null) {
            return null;
        }
        $now = $this->clock->now()->getTimestamp();
        $compte = $this->accounts->findById($session['accountId']);
        $revoquees = $compte?->sessionsRevoqueesA();
        if ($compte === null
            || $now - $session['lastSeenAt'] > $this->inactivite
            || $now - $session['createdAt'] > $this->duree
            || ($revoquees !== null && $session['createdAt'] <= $revoquees)) {
            $this->sessions->remove($empreinte);

            return null;
        }
        if ($recente && $now - $session['createdAt'] > SecondFactorRules::SESSION_RECENTE) {
            return null;
        }
        $this->sessions->touch($empreinte, $now);

        return $session['accountId'];
    }
}
