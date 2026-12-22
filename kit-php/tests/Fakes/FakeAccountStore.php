<?php

declare(strict_types=1);

namespace TodoApp\Tests\Fakes;

use TodoApp\Domain\Account\Account;
use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Account\EmailAlreadyUsedException;
use TodoApp\Domain\Account\PasswordHasher;
use TodoApp\Domain\Account\TokenGenerator;

/** Comptes, hacheur et tirage en mémoire pour les tests (aucune DB, rien d'aléatoire). */
final class FakeAccountStore implements AccountRepository, PasswordHasher, TokenGenerator
{
    /** @var array<string,Account> */
    public array $accounts = [];
    /** @var array<string,string> comptes délégués : id → « émetteur\0sujet » (sans index de courriel) */
    public array $delegues = [];
    private int $seq = 0;

    public function findById(string $id): ?Account
    {
        return $this->accounts[$id] ?? null;
    }

    public function findByEmail(string $email): ?Account
    {
        foreach ($this->accounts as $account) {
            if ($account->email() === $email && !isset($this->delegues[$account->id()])) {
                return $account;
            }
        }

        return null;
    }

    public function findByExternal(string $issuer, string $subject): ?Account
    {
        $id = array_search($issuer . "\0" . $subject, $this->delegues, true);

        return $id === false ? null : ($this->accounts[$id] ?? null);
    }

    public function addDelegated(Account $account, string $issuer, string $subject): void
    {
        if ($this->findByExternal($issuer, $subject) !== null) {
            throw new EmailAlreadyUsedException();
        }
        $this->accounts[$account->id()] = $account;
        $this->delegues[$account->id()] = $issuer . "\0" . $subject;
    }

    public function add(Account $account): void
    {
        if ($this->findByEmail($account->email()) !== null) {
            throw new EmailAlreadyUsedException();
        }
        $this->accounts[$account->id()] = $account;
    }

    public function changerHachage(string $id, string $ancien, string $nouveau): bool
    {
        $a = $this->accounts[$id] ?? null;
        if ($a === null || $a->passwordHash() !== $ancien) {
            return false;
        }
        $this->accounts[$id] = new \TodoApp\Domain\Account\Account($a->id(), $a->email(), $nouveau, $a->createdAt(), $a->sessionsRevoqueesA());

        return true;
    }

    /** @var list<array{0:string,1:bool}> appels de reecrireCourriel (le stockage protégé est éprouvé par le gate integration) */
    public array $reecritures = [];

    /** @var array<string,true> comptes dont le courriel est (réputé) protégé */
    public array $courrielsProteges = [];

    public function reecrireCourriel(string $id, bool $seulementClair = false): bool
    {
        $this->reecritures[] = [$id, $seulementClair];
        if (!isset($this->accounts[$id]) || ($seulementClair && isset($this->courrielsProteges[$id]))) {
            return false;
        }
        $this->courrielsProteges[$id] = true;

        return true;
    }

    public function revoquerSessions(string $id, int $instant): void
    {
        $a = $this->accounts[$id] ?? null;
        if ($a !== null) {
            $this->accounts[$id] = new \TodoApp\Domain\Account\Account($a->id(), $a->email(), $a->passwordHash(), $a->createdAt(), $instant);
        }
    }

    public function delete(string $id): bool
    {
        $existait = isset($this->accounts[$id]);
        unset($this->accounts[$id]);

        return $existait;
    }

    public function ids(?string $apres, int $taille): array
    {
        $ids = array_map('strval', array_keys($this->accounts));
        sort($ids);
        $ids = array_values(array_filter($ids, static fn (string $id): bool => $apres === null || strcmp($id, $apres) > 0));

        return array_slice($ids, 0, max(1, $taille));
    }

    public function hash(string $plainPassword): string
    {
        return 'hache:' . strrev($plainPassword);
    }

    public function verify(string $hash, string $plainPassword): bool
    {
        return $hash === $this->hash($plainPassword);
    }

    public function needsRehash(string $hash): bool
    {
        return false;
    }

    public function generate(): string
    {
        return 'secret-' . (++$this->seq);
    }
}
