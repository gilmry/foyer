<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PHPUnit\Framework\TestCase;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Domain\Account\Totp;
use TodoApp\Domain\Protection\CleDonnees;
use TodoApp\Domain\Protection\CleEnveloppee;

/** Détails du domaine que le gate `mutation` exige : base 32 incomplète, normalisation, masquage, version d'enveloppe. */
final class DetailsDomaineTest extends TestCase
{
    /** @edge — base 32 (RFC 4648) d'une longueur qui ne tombe pas sur 5 bits : le dernier bloc est complété à droite */
    public function testBase32DernierBlocComplete(): void
    {
        self::assertSame('ME', Totp::base32('a'));
        self::assertSame('MFRA', Totp::base32('ab'));
    }

    /** @edge — un code de récupération recopié avec tabulation ou retour à la ligne se normalise */
    public function testNormalisationDuCodeRecopie(): void
    {
        self::assertSame('abcdefghjkmn', SecondFactorRules::normaliserCode("\tABCD-EFGH JKMN\n"));
    }

    /** @security SEC-K43 — une clé de données s'affiche masquée */
    public function testCleDonneesMasqueeALAffichage(): void
    {
        $affiche = print_r(new CleDonnees(str_repeat("\x01", 32)), true);
        self::assertStringContainsString('***', $affiche);
    }

    /** @edge — la version de la clé maîtresse ne se lit qu'en tête de l'enveloppe */
    public function testVersionMaitresseEnTeteSeulement(): void
    {
        self::assertSame(3, (new CleEnveloppee('vault:v3:abc'))->versionMaitresse());
        self::assertNull((new CleEnveloppee('x-vault:v3:abc'))->versionMaitresse());
    }
}
