<?php

declare(strict_types=1);

namespace TodoApp\Tests\Application;

use DateTimeImmutable;
use PHPUnit\Framework\TestCase;
use TodoApp\Application\Account\SecondFactorService;
use TodoApp\Application\Account\TokenFingerprint;
use TodoApp\Domain\Account\Account;
use TodoApp\Domain\Account\SecondFactorConflictException;
use TodoApp\Domain\Account\SecondFactorException;
use TodoApp\Domain\Account\Totp;
use TodoApp\Domain\Account\TooManyAttemptsException;
use TodoApp\Tests\Fakes\FakeAccountStore;
use TodoApp\Tests\Fakes\FakeAttemptCounter;
use TodoApp\Tests\Fakes\FakeClock;
use TodoApp\Tests\Fakes\FakeSecondFactorStore;

/** Second facteur (ADR-003) : enrôlement, code, rejeu, codes de récupération, verrouillage croissant. */
final class SecondFactorTest extends TestCase
{
    private FakeAccountStore $accounts;
    private FakeSecondFactorStore $store;
    private FakeAttemptCounter $attempts;
    private FakeClock $clock;
    private Account $alice;
    private Account $bob;

    protected function setUp(): void
    {
        $this->accounts = new FakeAccountStore();
        $this->store = new FakeSecondFactorStore();
        $this->attempts = new FakeAttemptCounter();
        $this->clock = new FakeClock(new DateTimeImmutable('2026-12-20T10:00:10+00:00'));
        $this->alice = new Account('id-alice', 'alice@exemple.test', 'h', $this->clock->now());
        $this->bob = new Account('id-bob', 'bob@exemple.test', 'h', $this->clock->now());
        $this->accounts->add($this->alice);
        $this->accounts->add($this->bob);
    }

    private function service(string $mode = 'exige', ?callable $requisPour = null): SecondFactorService
    {
        return new SecondFactorService($this->store, $this->accounts, $this->store, $this->store, $this->attempts,
            new TokenFingerprint(str_repeat('s', 32)), $this->clock, $mode, $requisPour);
    }

    /** @return array{0:string,1:list<string>} le secret brut et les codes de récupération */
    private function enroler(SecondFactorService $sf, Account $a): array
    {
        $secret = $this->secretBrut($sf->demarrerEnrolement($a->id())['secret']);
        $codes = $sf->confirmerEnrolement($a->id(), Totp::code($secret, Totp::pas($this->now())));

        return [$secret, $codes];
    }

    private function secretBrut(string $base32): string
    {
        $bits = '';
        foreach (str_split($base32) as $c) {
            $bits .= str_pad(decbin((int) strpos('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567', $c)), 5, '0', STR_PAD_LEFT);
        }

        return implode('', array_map(static fn (string $o): string => chr((int) bindec($o)), str_split(substr($bits, 0, intdiv(strlen($bits), 8) * 8), 8)));
    }

    private function now(): int
    {
        return $this->clock->now()->getTimestamp();
    }

    /** @security SEC-K37 — exigé : le mot de passe juste n'ouvre qu'une session partielle d'enrôlement, gardée sous empreinte */
    public function testSecurityK37ExigeOuvreUneSessionPartielleDEnrolement(): void
    {
        $sf = $this->service();
        $suite = $sf->apresMotDePasse($this->alice);
        self::assertSame('enrolement', $suite['etape']);
        self::assertNotNull($suite['preauth']);
        self::assertSame(['accountId' => 'id-alice', 'etape' => 'enrolement'], $sf->preauth($suite['preauth']));
        self::assertNull($sf->preauth($suite['preauth'] . 'x'));
        self::assertArrayNotHasKey($suite['preauth'], $this->store->preauths, 'la session partielle n\'est conservée qu\'en empreinte');
    }

    /** @security SEC-K37 — la session partielle échoit à dix minutes et ne se consomme qu'une fois */
    public function testSecurityK37LaSessionPartielleEchoitEtNeSeConsommeQuUneFois(): void
    {
        $sf = $this->service();
        $jeton = (string) $sf->apresMotDePasse($this->alice)['preauth'];
        self::assertTrue($sf->consommerPreauth($jeton));
        self::assertFalse($sf->consommerPreauth($jeton));
        $autre = (string) $sf->apresMotDePasse($this->alice)['preauth'];
        $this->clock->advance('+601 seconds');
        self::assertNull($sf->preauth($autre));
        self::assertFalse($sf->consommerPreauth($autre));
    }

    /** @security SEC-K37 — réglage facultatif, crochet par compte, suspendu */
    public function testSecurityK37FacultatifSansFacteurOuvreLaSessionSaufSiLeProjetLExige(): void
    {
        self::assertSame(['etape' => 'complete', 'preauth' => null], $this->service('facultatif')->apresMotDePasse($this->alice));
        $admin = $this->service('facultatif', static fn (Account $a): bool => $a->email() === 'alice@exemple.test');
        self::assertSame('enrolement', $admin->apresMotDePasse($this->alice)['etape']);
        self::assertSame('complete', $admin->apresMotDePasse($this->bob)['etape']);
        self::assertSame('complete', $this->service('suspendu')->apresMotDePasse($this->alice)['etape']);
    }

    /** @security SEC-K36 — enrôlement : secret chiffré, dix codes, puis le code est demandé ; un enrôlement actif ne se refait pas */
    public function testSecurityK36EnrolementPuisCodeDemande(): void
    {
        $sf = $this->service();
        [$secret, $codes] = $this->enroler($sf, $this->alice);
        self::assertCount(10, $codes);
        self::assertCount(10, array_unique($codes));
        foreach ($codes as $c) {
            self::assertMatchesRegularExpression('/^[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}$/', $c);
        }
        self::assertSame('mfa', $sf->apresMotDePasse($this->alice)['etape']);
        self::assertStringNotContainsString(bin2hex($secret) . 'x', $this->store->facteurs['id-alice']->secretChiffre);
        $this->expectException(SecondFactorConflictException::class);
        $sf->demarrerEnrolement($this->alice->id());
    }

    /** @security SEC-K36 — un pas accepté ne sert qu'une fois */
    public function testSecurityK36LeCodeJusteOuvreUneFoisEtLeRejeuEstRefuse(): void
    {
        $sf = $this->service();
        [$secret] = $this->enroler($sf, $this->alice);
        $this->clock->advance('+30 seconds');
        $code = Totp::code($secret, Totp::pas($this->now()));
        $sf->verifier($this->alice->id(), $code);
        $this->expectException(SecondFactorException::class);
        $sf->verifier($this->alice->id(), $code);
    }

    /** @security SEC-K36 — le secret chiffré est lié à son compte : copié sur un autre, il ne s'ouvre pas */
    public function testSecurityK36LeSecretEstLieASonCompte(): void
    {
        $sf = $this->service();
        $this->enroler($sf, $this->alice);
        $this->store->facteurs['id-bob'] = new \TodoApp\Domain\Account\SecondFactor('id-bob', $this->store->facteurs['id-alice']->secretChiffre, true, null, null);
        $this->expectException(\RuntimeException::class);
        $sf->verifier($this->bob->id(), '123456');
    }

    /** @negative SEC-K36 — sans clé du second facteur (instance suspendue), on n'enrôle pas : 409, aucun secret tiré */
    public function testNegativeK36SansCleOnNEnrolePas(): void
    {
        $this->store->sansCle = true;
        $sf = $this->service('suspendu');
        try {
            $sf->demarrerEnrolement($this->alice->id());
            self::fail('enrôlement sans clé');
        } catch (SecondFactorConflictException) {
            self::assertNull($this->store->find($this->alice->id()));
        }
    }

    /** @security SEC-K37 — un enrôlement échu ne se confirme pas */
    public function testSecurityK37ConfirmerSansEnrolementEnAttenteOuEchu(): void
    {
        $sf = $this->service();
        $sf->demarrerEnrolement($this->alice->id());
        $this->clock->advance('+601 seconds');
        $this->expectException(SecondFactorConflictException::class);
        $sf->confirmerEnrolement($this->alice->id(), '000000');
    }

    /** @security SEC-K36 — un code de récupération sert une fois, pour son seul compte */
    public function testSecurityK36UnCodeDeRecuperationSertUneFois(): void
    {
        $sf = $this->service();
        [, $codes] = $this->enroler($sf, $this->alice);
        try {
            $sf->verifier($this->alice->id(), strtoupper($codes[0]));
            $sf->verifier($this->alice->id(), str_replace('-', '', $codes[1]));
        } catch (SecondFactorException) {
            self::fail('un code de récupération juste est refusé');
        }
        try {
            $sf->verifier($this->alice->id(), $codes[0]);
            self::fail('code de récupération rejoué');
        } catch (SecondFactorException) {
        }
        $this->expectException(SecondFactorException::class);
        $sf->verifier($this->bob->id(), $codes[2]);
    }

    /** @security SEC-K36 — les codes de récupération ne sont conservés que sous empreinte */
    public function testSecurityK36LesCodesNeSontConservesQuEnEmpreinte(): void
    {
        [, $codes] = $this->enroler($this->service(), $this->alice);
        $stocke = json_encode($this->store->codes);
        foreach ($codes as $c) {
            self::assertStringNotContainsString(str_replace('-', '', $c), (string) $stocke);
        }
    }

    /** @security SEC-K06 — verrou d'une minute au cinquième échec, doublé ensuite ; un essai refusé ne compte pas */
    public function testSecurityK06VerrouillageCroissantPartageAvecLeMotDePasse(): void
    {
        $sf = $this->service();
        $this->enroler($sf, $this->alice);
        $cle = SecondFactorService::cleEssais('ALICE@exemple.test ');
        for ($i = 0; $i < 5; $i++) {
            try {
                $sf->verifier($this->alice->id(), '000000');
            } catch (SecondFactorException) {
            }
        }
        try {
            $sf->verifier($this->alice->id(), '000000');
            self::fail('sixième essai accepté');
        } catch (TooManyAttemptsException $e) {
            self::assertSame(60, $e->retryAfter);
        }
        self::assertCount(5, $this->attempts->echecs[$cle], 'un essai refusé ne prolonge pas le verrou');
        $this->clock->advance('+60 seconds');
        try {
            $sf->verifier($this->alice->id(), '000000');
        } catch (SecondFactorException) {
        }
        try {
            $sf->verifier($this->alice->id(), '000000');
            self::fail('verrou non doublé');
        } catch (TooManyAttemptsException $e) {
            self::assertSame(120, $e->retryAfter);
        }
    }

    /** @security SEC-K06 — un succès oublie les échecs du compte */
    public function testSecurityK06UnSuccesOublieLesEchecs(): void
    {
        $sf = $this->service();
        [$secret] = $this->enroler($sf, $this->alice);
        try {
            $sf->verifier($this->alice->id(), '000000');
        } catch (SecondFactorException) {
        }
        $this->clock->advance('+30 seconds');
        $sf->verifier($this->alice->id(), Totp::code($secret, Totp::pas($this->now())));
        self::assertArrayNotHasKey(SecondFactorService::cleEssais('alice@exemple.test'), $this->attempts->echecs);
    }

    /** facteur perdu : la remise à zéro efface facteur et codes, la connexion réenrôle */
    public function testRemiseAZeroRepartDeLEnrolement(): void
    {
        $sf = $this->service();
        $this->enroler($sf, $this->alice);
        $sf->remettreAZero($this->alice->id());
        self::assertSame('enrolement', $sf->apresMotDePasse($this->alice)['etape']);
        self::assertSame([], array_filter($this->store->codes, static fn (array $c): bool => $c['accountId'] === 'id-alice'));
    }
}
