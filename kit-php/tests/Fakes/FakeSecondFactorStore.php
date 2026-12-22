<?php

declare(strict_types=1);

namespace TodoApp\Tests\Fakes;

use TodoApp\Domain\Account\RandomBytes;
use TodoApp\Domain\Account\SecondFactor;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Domain\Account\SecondFactorStore;
use TodoApp\Domain\Account\SecretBox;

/** Second facteur en mémoire, avec une boîte à secret liée au compte et un aléa déterministe. */
final class FakeSecondFactorStore implements SecondFactorStore, SecretBox, RandomBytes
{
    /** @var array<string,SecondFactor> */
    public array $facteurs = [];
    /** @var array<string,array{accountId:string,utilise:bool}> */
    public array $codes = [];
    /** @var array<string,array{accountId:string,etape:string,jusqua:int}> */
    public array $preauths = [];
    private int $alea = 0;

    public function find(string $accountId): ?SecondFactor
    {
        return $this->facteurs[$accountId] ?? null;
    }

    public function startEnrolment(string $accountId, string $secretChiffre, int $jusqua): void
    {
        if (($this->facteurs[$accountId] ?? null)?->actif) {
            return;
        }
        $this->facteurs[$accountId] = new SecondFactor($accountId, $secretChiffre, false, null, $jusqua);
    }

    public function activate(string $accountId, int $pas, int $maintenant): bool
    {
        $f = $this->facteurs[$accountId] ?? null;
        if ($f === null || $f->actif || ($f->enAttenteJusqua ?? 0) < $maintenant) {
            return false;
        }
        $this->facteurs[$accountId] = new SecondFactor($accountId, $f->secretChiffre, true, $pas, null);

        return true;
    }

    public function advance(string $accountId, int $pas): bool
    {
        $f = $this->facteurs[$accountId] ?? null;
        if ($f === null || !$f->actif || ($f->dernierPas !== null && $f->dernierPas >= $pas)) {
            return false;
        }
        $this->facteurs[$accountId] = new SecondFactor($accountId, $f->secretChiffre, true, $pas, null);

        return true;
    }

    public function replaceRecoveryCodes(string $accountId, array $empreintes): void
    {
        $this->codes = array_filter($this->codes, static fn (array $c): bool => $c['accountId'] !== $accountId);
        foreach ($empreintes as $e) {
            $this->codes[$e] = ['accountId' => $accountId, 'utilise' => false];
        }
    }

    public function consumeRecoveryCode(string $accountId, string $empreinte, int $maintenant): bool
    {
        $c = $this->codes[$empreinte] ?? null;
        if ($c === null || $c['accountId'] !== $accountId || $c['utilise']) {
            return false;
        }
        $this->codes[$empreinte]['utilise'] = true;

        return true;
    }

    public function reset(string $accountId): void
    {
        unset($this->facteurs[$accountId]);
        $this->codes = array_filter($this->codes, static fn (array $c): bool => $c['accountId'] !== $accountId);
        $this->preauths = array_filter($this->preauths, static fn (array $p): bool => $p['accountId'] !== $accountId);
    }

    public function openPreauth(string $empreinte, string $accountId, string $etape, int $jusqua): void
    {
        $this->preauths[$empreinte] = ['accountId' => $accountId, 'etape' => $etape, 'jusqua' => $jusqua];
    }

    public function findPreauth(string $empreinte, int $maintenant): ?array
    {
        $p = $this->preauths[$empreinte] ?? null;

        return $p !== null && $p['jusqua'] >= $maintenant ? ['accountId' => $p['accountId'], 'etape' => $p['etape']] : null;
    }

    public function consumePreauth(string $empreinte, int $maintenant): bool
    {
        if ($this->findPreauth($empreinte, $maintenant) === null) {
            return false;
        }
        unset($this->preauths[$empreinte]);

        return true;
    }

    public function seal(string $clair, string $accountId): string
    {
        return 'scelle:' . $accountId . ':' . bin2hex($clair);
    }

    /** Faux : une instance `suspendu` sans clé du second facteur. */
    public bool $sansCle = false;

    public function disponible(): bool
    {
        return !$this->sansCle;
    }

    public function open(string $chiffre, string $accountId): string
    {
        $prefixe = 'scelle:' . $accountId . ':';
        if (!str_starts_with($chiffre, $prefixe)) {
            throw new \RuntimeException('secret d\'un autre compte');
        }

        return (string) hex2bin(substr($chiffre, strlen($prefixe)));
    }

    public function bytes(int $n): string
    {
        $sortie = '';
        while (strlen($sortie) < $n) {
            $sortie .= hash('sha256', 'alea' . $this->alea++, true);
        }

        return substr($sortie, 0, $n);
    }
}
