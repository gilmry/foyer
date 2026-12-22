<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PHPUnit\Framework\TestCase;
use RuntimeException;
use TodoApp\Adapter\Account\SodiumSecretBox;
use TodoApp\Domain\Protection\ChiffrementIntegriteException;

/** Secret du second facteur sous la clé d'instance `TODO_MFA_KEY`, rotation comprise (ADR-003, point 3). */
final class SodiumSecretBoxTest extends TestCase
{
    // Faible entropie, voulue : ce ne sont pas des secrets (Gitleaks ne les prend pas pour des clés).
    private const A = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    private const B = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

    /** @security SEC-K36 — le secret n'est conservé que chiffré, lié à son compte, sous la clé d'instance */
    public function testSecurityK36ChiffreLieAuCompte(): void
    {
        $box = new SodiumSecretBox(self::A);
        $chiffre = $box->seal('secret-totp', 'id-alice');
        self::assertStringStartsWith('sf2:', $chiffre);
        self::assertStringNotContainsString('secret-totp', (string) base64_decode(substr($chiffre, 4)));
        self::assertSame('secret-totp', $box->open($chiffre, 'id-alice'));
        $this->expectException(ChiffrementIntegriteException::class);
        $box->open($chiffre, 'id-bob');
    }

    /** @security SEC-K36 — rotation : l'ancienne clé reste lue, la nouvelle chiffre ; retirée, l'ancienne ne lit plus */
    public function testSecurityK36Rotation(): void
    {
        $ancien = (new SodiumSecretBox(self::A))->seal('s1', 'id-alice');
        $tournee = new SodiumSecretBox(self::B, ' ' . self::A . ' ,');
        self::assertSame('s1', $tournee->open($ancien, 'id-alice'));
        $neuf = $tournee->seal('s2', 'id-alice');
        self::assertSame('s2', (new SodiumSecretBox(self::B))->open($neuf, 'id-alice'));
        self::assertNotSame(substr((string) base64_decode(substr($ancien, 4)), 0, 8), substr((string) base64_decode(substr($neuf, 4)), 0, 8));
        $this->expectExceptionMessage('clé inconnue');
        (new SodiumSecretBox(self::B))->open($ancien, 'id-alice');
    }

    /** @negative SEC-K36 — une clé mal formée (longueur, caractères), courante ou ancienne, est refusée */
    public function testNegativeK36CleMalFormee(): void
    {
        foreach ([[substr(self::A, 1), ''], [str_repeat('g', 64), ''], [self::A, 'abc'], [self::A . 'a', '']] as [$cle, $anciennes]) {
            try {
                new SodiumSecretBox($cle, $anciennes);
                self::fail('clé acceptée : ' . strlen($cle));
            } catch (RuntimeException $e) {
                self::assertStringContainsString('64 caractères hexadécimaux', $e->getMessage());
            }
        }
    }

    /** @negative SEC-K36 — un chiffré d'un autre format, ou mal encodé, est refusé */
    public function testNegativeK36FormatInconnu(): void
    {
        $box = new SodiumSecretBox(self::A);
        foreach (['sf1:' . base64_encode(str_repeat('x', 60)), 'sf2:***'] as $chiffre) {
            try {
                $box->open($chiffre, 'id-alice');
                self::fail('format accepté');
            } catch (RuntimeException $e) {
                self::assertStringContainsString('format inconnu', $e->getMessage());
            }
        }
    }

    /** @security SEC-K36 — hors `suspendu`, la clé est exigée : sans elle, l'API ne sert rien */
    public function testSecurityK36CleExigeeHorsSuspendu(): void
    {
        foreach (['exige', 'facultatif'] as $mode) {
            try {
                SodiumSecretBox::depuisConfig(['second_factor' => $mode, 'mfa_key' => '']);
                self::fail('démarré sans clé en ' . $mode);
            } catch (RuntimeException $e) {
                self::assertStringContainsString('TODO_MFA_KEY', $e->getMessage());
            }
        }
        try {
            SodiumSecretBox::depuisConfig([]);
            self::fail('démarré sans clé par défaut');
        } catch (RuntimeException) {
        }
        $suspendue = SodiumSecretBox::depuisConfig(['second_factor' => 'suspendu', 'mfa_key' => '', 'mfa_key_anciennes' => self::A]);
        self::assertFalse($suspendue->disponible());
        self::assertTrue(SodiumSecretBox::depuisConfig(['second_factor' => 'exige', 'mfa_key' => self::A])->disponible());
        $this->expectExceptionMessage('aucune clé');
        $suspendue->seal('s', 'id-alice');
    }
}
