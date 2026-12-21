<?php

declare(strict_types=1);

namespace TodoApp\Application\Account;

use TodoApp\Domain\Account\Account;
use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Account\AccountRules;
use TodoApp\Domain\Account\AttemptCounter;
use TodoApp\Domain\Account\RandomBytes;
use TodoApp\Domain\Account\SecondFactorConflictException;
use TodoApp\Domain\Account\SecondFactorException;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Domain\Account\SecondFactorStore;
use TodoApp\Domain\Account\SecretBox;
use TodoApp\Domain\Account\TooManyAttemptsException;
use TodoApp\Domain\Todo\Clock;

/**
 * Second facteur (ADR-003 du kit) : étape après le mot de passe, session partielle, enrôlement
 * TOTP, vérification du code ou d'un code de récupération, verrouillage croissant partagé avec le
 * mot de passe. Les adaptateurs HTTP n'y ajoutent que les cookies.
 */
final class SecondFactorService
{
    /** @var \Closure(Account):bool */
    private readonly \Closure $requisPour;

    /** @param (callable(Account):bool)|null $requisPour crochet du projet : exiger le facteur pour un compte (un rôle) */
    public function __construct(
        private readonly SecondFactorStore $store,
        private readonly AccountRepository $accounts,
        private readonly SecretBox $box,
        private readonly RandomBytes $random,
        private readonly AttemptCounter $attempts,
        private readonly TokenFingerprint $fingerprint,
        private readonly Clock $clock,
        private readonly string $mode,
        ?callable $requisPour = null,
    ) {
        SecondFactorRules::mode($mode);
        $this->requisPour = $requisPour !== null ? \Closure::fromCallable($requisPour) : static fn (Account $a): bool => false;
    }

    public function mode(): string
    {
        return $this->mode;
    }

    /** Clé du compteur d'échecs : la même que celle du mot de passe. */
    public static function cleEssais(string $email): string
    {
        return 'compte:' . AccountRules::normalizeEmail($email);
    }

    /**
     * Après un mot de passe juste : l'étape, et la session partielle si un code ou un enrôlement
     * est attendu (rendue en clair une seule fois, conservée en empreinte).
     *
     * @return array{etape:string,preauth:?string}
     */
    public function apresMotDePasse(Account $account): array
    {
        $facteur = $this->store->find($account->id());
        $etape = SecondFactorRules::etape($this->mode, $facteur !== null && $facteur->actif, ($this->requisPour)($account));
        if ($etape === SecondFactorRules::COMPLETE) {
            return ['etape' => $etape, 'preauth' => null];
        }
        $jeton = rtrim(strtr(base64_encode($this->random->bytes(32)), '+/', '-_'), '=');
        $this->store->openPreauth($this->empreintePreauth($jeton), $account->id(), $etape, $this->now() + SecondFactorRules::PREAUTH_TTL);

        return ['etape' => $etape, 'preauth' => $jeton];
    }

    /** @return array{accountId:string,etape:string}|null */
    public function preauth(?string $jeton): ?array
    {
        if ($jeton === null || $jeton === '' || strlen($jeton) > 128) {
            return null;
        }

        return $this->store->findPreauth($this->empreintePreauth($jeton), $this->now());
    }

    public function consommerPreauth(string $jeton): bool
    {
        return $this->store->consumePreauth($this->empreintePreauth($jeton), $this->now());
    }

    /** @return array{secret:string,otpauthUri:string} montré une seule fois */
    public function demarrerEnrolement(string $accountId): array
    {
        $account = $this->compte($accountId);
        $facteur = $this->store->find($accountId);
        if ($facteur !== null && $facteur->actif) {
            throw new SecondFactorConflictException('Un second facteur est déjà actif.');
        }
        if (!$this->box->disponible()) {
            throw new SecondFactorConflictException('Le second facteur est suspendu sur cette instance.');
        }
        $secret = $this->random->bytes(\TodoApp\Domain\Account\Totp::OCTETS_SECRET);
        $this->store->startEnrolment($accountId, $this->box->seal($secret, $accountId), $this->now() + SecondFactorRules::ENROLEMENT_TTL);
        $base32 = \TodoApp\Domain\Account\Totp::base32($secret);

        return ['secret' => $base32, 'otpauthUri' => \TodoApp\Domain\Account\Totp::uri('Todo', $account->email(), $base32)];
    }

    /**
     * Active le facteur sur son premier code juste et rend dix codes de récupération (une fois).
     *
     * @return list<string>
     */
    public function confirmerEnrolement(string $accountId, string $code): array
    {
        $account = $this->compte($accountId);
        $cle = self::cleEssais($account->email());
        $this->reserver($cle);
        $facteur = $this->store->find($accountId);
        if ($facteur === null || $facteur->actif || ($facteur->enAttenteJusqua ?? PHP_INT_MIN) < $this->now()) {
            $this->attempts->release($cle);
            throw new SecondFactorConflictException('Aucun enrôlement en attente.');
        }
        $pas = \TodoApp\Domain\Account\Totp::verifier($this->box->open($facteur->secretChiffre, $accountId), $code, $this->now(), null);
        if ($pas === null || !$this->store->activate($accountId, $pas, $this->now())) {
            throw new SecondFactorException('Code refusé.');
        }
        $codes = [];
        $empreintes = [];
        for ($i = 0; $i < SecondFactorRules::CODES_RECUPERATION; $i++) {
            $code = $this->codeAleatoire();
            $codes[] = SecondFactorRules::formaterCode($code);
            $empreintes[] = $this->empreinteCode($accountId, $code);
        }
        $this->store->replaceRecoveryCodes($accountId, $empreintes);
        $this->attempts->reset($cle);

        return $codes;
    }

    /** Code de l'application (6 chiffres) ou code de récupération. */
    public function verifier(string $accountId, string $code): void
    {
        $account = $this->compte($accountId);
        $cle = self::cleEssais($account->email());
        $this->reserver($cle);
        $facteur = $this->store->find($accountId);
        if ($facteur === null || !$facteur->actif) {
            throw new SecondFactorException('Code refusé.');
        }
        if (preg_match('/^\d{6}$/', $code) === 1) {
            $pas = \TodoApp\Domain\Account\Totp::verifier($this->box->open($facteur->secretChiffre, $accountId), $code, $this->now(), $facteur->dernierPas);
            $ok = $pas !== null && $this->store->advance($accountId, $pas);
        } else {
            $normalise = SecondFactorRules::normaliserCode($code);
            $ok = strlen($normalise) === SecondFactorRules::LONGUEUR_CODE
                && $this->store->consumeRecoveryCode($accountId, $this->empreinteCode($accountId, $normalise), $this->now());
        }
        if (!$ok) {
            throw new SecondFactorException('Code refusé.');
        }
        $this->attempts->reset($cle);
    }

    /** Opérateur : remise à zéro du facteur (la prochaine connexion repart de l'enrôlement). */
    public function remettreAZero(string $accountId): void
    {
        $this->store->reset($accountId);
    }

    private function reserver(string $cle): void
    {
        $r = $this->attempts->reserveFailure($cle, $this->now());
        if (!$r['accepted']) {
            throw new TooManyAttemptsException(max(1, $r['retryAfter']));
        }
    }

    private function compte(string $accountId): Account
    {
        return $this->accounts->findById($accountId) ?? throw new SecondFactorException('Code refusé.');
    }

    private function codeAleatoire(): string
    {
        $alphabet = SecondFactorRules::ALPHABET_CODE;
        $code = '';
        while (strlen($code) < SecondFactorRules::LONGUEUR_CODE) {
            $o = ord($this->random->bytes(1));
            // Rejet des octets au-delà du plus grand multiple de la taille de l'alphabet : pas de biais.
            if ($o < 256 - (256 % strlen($alphabet))) {
                $code .= $alphabet[$o % strlen($alphabet)];
            }
        }

        return $code;
    }

    private function empreintePreauth(string $jeton): string
    {
        return $this->fingerprint->of('preauth:' . $jeton);
    }

    private function empreinteCode(string $accountId, string $code): string
    {
        return $this->fingerprint->of('recuperation:' . $accountId . ':' . $code);
    }

    private function now(): int
    {
        return $this->clock->now()->getTimestamp();
    }
}
