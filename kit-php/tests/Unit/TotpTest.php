<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PHPUnit\Framework\TestCase;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Domain\Account\Totp;

/** TOTP (RFC 6238) : vecteurs officiels, fenêtre, rejeu ; règles du verrou et des étapes. */
final class TotpTest extends TestCase
{
    private const SECRET = '12345678901234567890';

    /** @security SEC-K36 — vecteurs de l'annexe B de la RFC 6238 */
    public function testSecurityK36VecteursDeLaRfc6238(): void
    {
        // Annexe B de la RFC 6238 (SHA-1), six derniers chiffres.
        foreach ([59 => '287082', 1111111109 => '081804', 1111111111 => '050471', 1234567890 => '005924', 2000000000 => '279037'] as $t => $code) {
            self::assertSame($code, Totp::code(self::SECRET, Totp::pas($t)), "t=$t");
        }
    }

    /** @security SEC-K36 — un pas d'écart au plus */
    public function testSecurityK36UnPasDeToleranceDePartEtDAutre(): void
    {
        $t = 1111111111;
        $p = Totp::pas($t);
        self::assertSame($p - 1, Totp::verifier(self::SECRET, Totp::code(self::SECRET, $p - 1), $t, null));
        self::assertSame($p + 1, Totp::verifier(self::SECRET, Totp::code(self::SECRET, $p + 1), $t, null));
        self::assertNull(Totp::verifier(self::SECRET, Totp::code(self::SECRET, $p - 2), $t, null));
        self::assertNull(Totp::verifier(self::SECRET, Totp::code(self::SECRET, $p + 2), $t, null));
    }

    /** @security SEC-K36 — un pas déjà accepté, ou antérieur, est refusé */
    public function testSecurityK36UnPasDejaAccepteEstRefuse(): void
    {
        $t = 1111111111;
        $p = Totp::pas($t);
        $code = Totp::code(self::SECRET, $p);
        self::assertSame($p, Totp::verifier(self::SECRET, $code, $t, $p - 1));
        self::assertNull(Totp::verifier(self::SECRET, $code, $t, $p), 'rejeu du même pas');
        self::assertNull(Totp::verifier(self::SECRET, Totp::code(self::SECRET, $p - 1), $t, $p), 'pas antérieur');
    }

    /** @negative un code mal formé est refusé */
    public function testNegativeUnCodeMalFormeEstRefuse(): void
    {
        foreach (['', '12345', '1234567', 'abcdef', ' 287082'] as $code) {
            self::assertNull(Totp::verifier(self::SECRET, $code, 59, null));
        }
    }

    /** clé en base 32 et lien otpauth */
    public function testBase32EtLien(): void
    {
        self::assertSame('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', Totp::base32(self::SECRET));
        self::assertStringStartsWith('otpauth://totp/Todo:a%40b.test?secret=GEZ', Totp::uri('Todo', 'a@b.test', Totp::base32(self::SECRET)));
    }

    /** @security SEC-K06 — une minute au cinquième échec, doublée, plafonnée à une heure */
    public function testSecurityK06VerrouCroissantPlafonne(): void
    {
        self::assertSame(0, SecondFactorRules::dureeVerrou(4));
        self::assertSame(60, SecondFactorRules::dureeVerrou(5));
        self::assertSame(120, SecondFactorRules::dureeVerrou(6));
        self::assertSame(240, SecondFactorRules::dureeVerrou(7));
        self::assertSame(3600, SecondFactorRules::dureeVerrou(12));
        self::assertSame(3600, SecondFactorRules::dureeVerrou(1000));
    }

    /** @security SEC-K37 — étape après le mot de passe selon le réglage */
    public function testSecurityK37EtapeApresLeMotDePasse(): void
    {
        self::assertSame('enrolement', SecondFactorRules::etape('exige', false, false));
        self::assertSame('mfa', SecondFactorRules::etape('exige', true, false));
        self::assertSame('mfa', SecondFactorRules::etape('facultatif', true, false));
        self::assertSame('complete', SecondFactorRules::etape('facultatif', false, false));
        self::assertSame('enrolement', SecondFactorRules::etape('facultatif', false, true));
        self::assertSame('complete', SecondFactorRules::etape('suspendu', true, true));
        $this->expectException(\InvalidArgumentException::class);
        SecondFactorRules::mode('optionnel');
    }
}
