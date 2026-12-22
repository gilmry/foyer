<?php

declare(strict_types=1);

namespace TodoApp\Application\Account;

use TodoApp\Domain\Account\SessionRepository;
use TodoApp\Domain\Account\TokenGenerator;
use TodoApp\Domain\Todo\Clock;

/**
 * Cas d'usage : ouvrir la session d'un compte authentifié par le fournisseur (adaptateur vanilla en
 * identité déléguée, ADR-005). La valeur en clair n'existe que dans le retour, pour le cookie ;
 * seule son empreinte est persistée. Les sessions échues sont purgées au passage.
 */
final class OuvrirSession
{
    public const PREFIX = 'kses_';

    public function __construct(
        private readonly SessionRepository $sessions,
        private readonly TokenGenerator $generator,
        private readonly Clock $clock,
        private readonly TokenFingerprint $fingerprint,
        private readonly int $inactivite,
        private readonly int $duree,
    ) {
    }

    public function execute(string $accountId): string
    {
        $now = $this->clock->now()->getTimestamp();
        $this->sessions->removeExpired($now - $this->inactivite, $now - $this->duree);
        $valeur = self::PREFIX . $this->generator->generate();
        $this->sessions->add($this->fingerprint->of($valeur), $accountId, $now);

        return $valeur;
    }
}
