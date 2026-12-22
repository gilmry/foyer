<?php

declare(strict_types=1);

namespace TodoApp\Tests\Application;

use DateTimeImmutable;
use PHPUnit\Framework\TestCase;
use TodoApp\Application\Account\SecondFactorService;
use TodoApp\Application\Account\TokenFingerprint;
use TodoApp\Domain\Account\Account;
use TodoApp\Domain\Account\AttemptCounter;
use TodoApp\Domain\Account\RandomBytes;
use TodoApp\Domain\Account\SecondFactorConflictException;
use TodoApp\Domain\Account\SecondFactorException;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Domain\Account\Totp;
use TodoApp\Domain\Account\TooManyAttemptsException;
use TodoApp\Tests\Fakes\FakeAccountStore;
use TodoApp\Tests\Fakes\FakeAttemptCounter;
use TodoApp\Tests\Fakes\FakeClock;
use TodoApp\Tests\Fakes\FakeSecondFactorStore;

/**
 * Second facteur (ADR-003), au détail : forme des secrets tirés, empreintes, bornes, tirage sans
 * biais des codes de récupération. Complète SecondFactorTest (le gate `mutation` les exige).
 */
final class SecondFactorDetailTest extends TestCase
{
    private const CLE = 'ssssssssssssssssssssssssssssssss';

    private FakeAccountStore $accounts;
    private FakeSecondFactorStore $store;
    private FakeAttemptCounter $attempts;
    private FakeClock $clock;
    private Account $alice;

    protected function setUp(): void
    {
        $this->accounts = new FakeAccountStore();
        $this->store = new FakeSecondFactorStore();
        $this->attempts = new FakeAttemptCounter();
        $this->clock = new FakeClock(new DateTimeImmutable('2026-12-20T10:00:10+00:00'));
        $this->alice = new Account('id-alice', 'alice@exemple.test', 'h', $this->clock->now());
        $this->accounts->add($this->alice);
    }

    private function service(?RandomBytes $random = null, ?AttemptCounter $attempts = null): SecondFactorService
    {
        return new SecondFactorService($this->store, $this->accounts, $this->store, $random ?? $this->store,
            $attempts ?? $this->attempts, new TokenFingerprint(self::CLE), $this->clock, 'exige');
    }

    private function empreinte(string $valeur): string
    {
        return (new TokenFingerprint(self::CLE))->of($valeur);
    }

    private function now(): int
    {
        return $this->clock->now()->getTimestamp();
    }

    /** @return string le secret brut, enrôlement démarré */
    private function demarrer(SecondFactorService $sf): string
    {
        $base32 = $sf->demarrerEnrolement('id-alice')['secret'];
        $bits = '';
        foreach (str_split($base32) as $c) {
            $bits .= str_pad(decbin((int) strpos('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567', $c)), 5, '0', STR_PAD_LEFT);
        }

        return implode('', array_map(static fn (string $o): string => chr((int) bindec($o)), str_split(substr($bits, 0, intdiv(strlen($bits), 8) * 8), 8)));
    }

    /** @negative — un mode inconnu est refusé dès la construction */
    public function testModeInconnuRefuse(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        new SecondFactorService($this->store, $this->accounts, $this->store, $this->store, $this->attempts,
            new TokenFingerprint(self::CLE), $this->clock, 'parfois');
    }

    /** @security SEC-K06 — le compteur du code est celui du mot de passe : même clé, courriel normalisé */
    public function testCleEssaisPartageeAvecLeMotDePasse(): void
    {
        self::assertSame('compte:alice@exemple.test', SecondFactorService::cleEssais('  Alice@Exemple.TEST '));
    }

    /** @security SEC-K37 — session partielle : 32 octets d'aléa en base64url sans remplissage, conservée sous empreinte préfixée */
    public function testSessionPartielleFormeEtEmpreinte(): void
    {
        $jeton = (string) $this->service()->apresMotDePasse($this->alice)['preauth'];
        self::assertMatchesRegularExpression('/^[A-Za-z0-9_-]{43}$/', $jeton);
        self::assertSame([$this->empreinte('preauth:' . $jeton)], array_keys($this->store->preauths));
    }

    /** @edge — un jeton de session partielle de 128 caractères est lu ; au-delà, vide ou absent, il ne l'est pas */
    public function testSessionPartielleBornes(): void
    {
        $sf = $this->service();
        $limite = str_repeat('a', 128);
        $this->store->openPreauth($this->empreinte('preauth:' . $limite), 'id-alice', 'mfa', $this->now() + 60);
        $this->store->openPreauth($this->empreinte('preauth:' . $limite . 'a'), 'id-alice', 'mfa', $this->now() + 60);
        $this->store->openPreauth($this->empreinte('preauth:'), 'id-alice', 'mfa', $this->now() + 60);
        self::assertSame(['accountId' => 'id-alice', 'etape' => 'mfa'], $sf->preauth($limite));
        self::assertNull($sf->preauth($limite . 'a'));
        self::assertNull($sf->preauth(''));
        self::assertNull($sf->preauth(null));
    }

    /** @edge — l'enrôlement se confirme jusqu'à la dernière seconde de sa fenêtre */
    public function testEnrolementConfirmeALaDerniereSeconde(): void
    {
        $sf = $this->service();
        $secret = $this->demarrer($sf);
        $this->clock->advance('+' . SecondFactorRules::ENROLEMENT_TTL . ' seconds');
        self::assertCount(10, $sf->confirmerEnrolement('id-alice', Totp::code($secret, Totp::pas($this->now()))));
    }

    /** @negative — sans enrôlement en attente : conflit, et l'essai réservé est rendu (pas d'échec compté) */
    public function testConfirmerSansEnrolementRendLEssai(): void
    {
        try {
            $this->service()->confirmerEnrolement('id-alice', '123456');
            self::fail('conflit attendu');
        } catch (SecondFactorConflictException) {
        }
        self::assertSame([], $this->attempts->echecs[SecondFactorService::cleEssais('alice@exemple.test')] ?? []);
    }

    /** @security SEC-K36 — sans facteur actif, aucun code n'est accepté */
    public function testVerifierSansFacteurRefuse(): void
    {
        $this->expectException(SecondFactorException::class);
        $this->service()->verifier('id-alice', '123456');
    }

    /** @negative — compte inconnu : refusé comme un code faux */
    public function testVerifierCompteInconnuRefuse(): void
    {
        $this->expectException(SecondFactorException::class);
        $this->service()->verifier('id-inconnu', '123456');
    }

    /** @security SEC-K36 — six chiffres EXACTEMENT : un code de récupération qui commence ou finit par six chiffres reste un code de récupération, lié au compte par son empreinte */
    public function testCodeDeRecuperationQuiRessembleAUnCodeTotp(): void
    {
        $sf = $this->service();
        $secret = $this->demarrer($sf);
        $sf->confirmerEnrolement('id-alice', Totp::code($secret, Totp::pas($this->now())));
        $this->store->replaceRecoveryCodes('id-alice', [
            $this->empreinte('recuperation:id-alice:abcdef234567'),
            $this->empreinte('recuperation:id-alice:234567abcdef'),
        ]);
        $sf->verifier('id-alice', 'abcdef234567');
        $sf->verifier('id-alice', '234567abcdef');
        $this->addToAssertionCount(1);
    }

    /** @security SEC-K06 — verrou : Retry-After d'une seconde au moins, jamais zéro, et la durée rendue telle quelle */
    public function testRetryAfterAuMoinsUneSeconde(): void
    {
        foreach ([0 => 1, 1 => 1, 7 => 7] as $rendu => $attendu) {
            $compteur = new class ($rendu) implements AttemptCounter {
                public function __construct(private readonly int $rendu)
                {
                }

                public function reserveFailure(string $key, int $maintenant): array
                {
                    return ['accepted' => false, 'retryAfter' => $this->rendu];
                }

                public function release(string $key): void
                {
                }

                public function reset(string $key): void
                {
                }
            };
            try {
                $this->service(null, $compteur)->verifier('id-alice', '123456');
                self::fail('verrou attendu');
            } catch (TooManyAttemptsException $e) {
                self::assertSame($attendu, $e->retryAfter);
                self::assertSame('Trop d\'essais. Réessayez plus tard.', $e->getMessage());
            }
        }
    }

    /** @security SEC-K36 — codes de récupération tirés sans biais : un octet au-delà du plus grand multiple de l'alphabet est rejeté */
    public function testCodesDeRecuperationSansBiais(): void
    {
        $taille = strlen(SecondFactorRules::ALPHABET_CODE);
        $seuil = 256 - (256 % $taille);
        $alea = new class ($seuil) implements RandomBytes {
            private int $n = 0;

            public function __construct(private readonly int $seuil)
            {
            }

            public function bytes(int $n): string
            {
                if ($n !== 1) {
                    return str_repeat("\x2a", $n);
                }
                $o = $this->n++ % 2 === 0 ? $this->seuil : $this->seuil - 1;

                return chr($o);
            }
        };
        $sf = $this->service($alea);
        $secret = $this->demarrer($sf);
        $codes = $sf->confirmerEnrolement('id-alice', Totp::code($secret, Totp::pas($this->now())));
        $c = SecondFactorRules::ALPHABET_CODE[($seuil - 1) % $taille];
        $attendu = SecondFactorRules::formaterCode(str_repeat($c, SecondFactorRules::LONGUEUR_CODE));
        self::assertSame(array_fill(0, 10, $attendu), $codes);
    }
}
