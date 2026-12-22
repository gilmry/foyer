<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PHPUnit\Framework\TestCase;
use TodoApp\Adapter\Protection\ChiffreurLocal;
use TodoApp\Adapter\Protection\ChiffreurOpenBao;
use TodoApp\Adapter\Protection\ProtectionFactory;
use TodoApp\Domain\Protection\ChiffrementIndisponibleException;
use TodoApp\Domain\Protection\ChiffrementIntegriteException;
use TodoApp\Domain\Protection\CleEnveloppee;

/** Choix et refus de configuration de la protection par personne (ADR-002 du kit). */
final class ProtectionFactoryTest extends TestCase
{
    // Faible entropie, voulue : ce n'est pas un secret (le gate plancher, Gitleaks, ne le prend pas pour une clé).
    private const SECRET = 'ssssssssssssssssssssssssssssssssssssssss';

    /** @param array<string,string> $protection */
    private static function config(array $protection, string $publicUrl = ''): array
    {
        return ['secret' => self::SECRET, 'public_url' => $publicUrl, 'protection' => $protection + ['mode' => 'par-personne']];
    }

    private static function refus(array $config): string
    {
        try {
            ProtectionFactory::chiffreur($config);
        } catch (\RuntimeException $e) {
            return $e->getMessage();
        }
        self::fail('refus attendu');
    }

    /** @happy — `local` en développement, `openbao` par AppRole */
    public function testVariants(): void
    {
        self::assertInstanceOf(ChiffreurLocal::class, ProtectionFactory::chiffreur(self::config(['chiffrement' => 'local'])));
        self::assertInstanceOf(ChiffreurOpenBao::class, ProtectionFactory::chiffreur(self::config([
            'chiffrement' => 'openbao', 'openbao_addr' => 'http://127.0.0.1:1', 'openbao_role_id' => 'r', 'openbao_secret_id' => 's',
        ])));
        self::assertFalse(ProtectionFactory::parPersonne(['protection' => ['mode' => 'clair']]));
        self::assertTrue(ProtectionFactory::parPersonne(['protection' => ['mode' => 'par-personne']]));
    }

    /** @security SEC-K45 — `local` (clé maîtresse dans la configuration) est refusé dès qu'une adresse publique est posée */
    public function testLocalRefusedOutsideDevelopment(): void
    {
        self::assertStringContainsString('développement', self::refus(self::config(['chiffrement' => 'local'], 'https://exemple.test')));
    }

    /** @security SEC-K45 — AppRole et jeton sont exclusifs ; un accès incomplet est refusé, sans écho du secret */
    public function testOpenBaoAccessIsExclusiveAndComplete(): void
    {
        $base = ['chiffrement' => 'openbao', 'openbao_addr' => 'http://127.0.0.1:1'];
        $m = self::refus(self::config($base + ['openbao_role_id' => 'r', 'openbao_secret_id' => 'SID-SECRET', 'openbao_jeton' => 'JETON-SECRET']));
        self::assertStringContainsString('exclusifs', $m);
        self::assertStringNotContainsString('SECRET', $m);
        self::assertStringContainsString('OPENBAO_SECRET_ID', self::refus(self::config($base + ['openbao_role_id' => 'r'])));
        self::assertStringContainsString('manquant', self::refus(self::config($base)));
        self::assertStringContainsString('OPENBAO_ADDR', self::refus(self::config(['chiffrement' => 'openbao', 'openbao_jeton' => 'j'])));
    }

    /** @negative — `par-personne` sans variante, ou un mode inconnu : refus */
    public function testUnknownSettingsRefused(): void
    {
        self::assertStringContainsString('CHIFFREMENT', self::refus(self::config(['chiffrement' => ''])));
        $this->expectException(\RuntimeException::class);
        ProtectionFactory::parPersonne(['protection' => ['mode' => 'rot13']]);
    }

    /** @security SEC-K40 — variante locale : aller-retour, et un contexte différent ne déchiffre pas */
    public function testLocalRoundTripIsBoundToContext(): void
    {
        $c = new ChiffreurLocal(self::SECRET);
        [$cle, $enveloppee] = $c->nouvelleCle();
        self::assertStringStartsWith('local:', $enveloppee->valeur);
        $rouverte = $c->desenvelopper($enveloppee);
        self::assertSame($cle->octets(), $rouverte->octets());
        $chiffre = $c->chiffrerChamp($rouverte, 'todo:1:title', 'bonjour');
        self::assertSame('bonjour', $c->dechiffrerChamp($cle, 'todo:1:title', $chiffre));

        $this->expectException(ChiffrementIntegriteException::class);
        $c->dechiffrerChamp($cle, 'todo:2:title', $chiffre);
    }

    /** @security SEC-K43 — une enveloppe locale ne s'ouvre pas avec le secret d'une autre instance */
    public function testLocalEnvelopeNeedsSameInstanceSecret(): void
    {
        [, $enveloppee] = (new ChiffreurLocal(self::SECRET))->nouvelleCle();

        $this->expectException(ChiffrementIntegriteException::class);
        (new ChiffreurLocal(str_repeat('x', 40)))->desenvelopper($enveloppee);
    }

    /** @security SEC-K41 — OpenBao injoignable : indisponible (503), jamais une clé inventée */
    public function testUnreachableOpenBaoIsUnavailable(): void
    {
        $c = new ChiffreurOpenBao('http://127.0.0.1:1', 'kit-php', 'jeton', null, null, 1);

        $this->expectException(ChiffrementIndisponibleException::class);
        $c->desenvelopper(new CleEnveloppee('vault:v1:AAAA'));
    }

    /** @edge — version de la clé maîtresse lue sur l'enveloppe */
    public function testEnvelopeVersion(): void
    {
        self::assertSame(12, (new CleEnveloppee('vault:v12:abc'))->versionMaitresse());
        self::assertNull((new CleEnveloppee('local:abc'))->versionMaitresse());
        self::assertNull((new CleEnveloppee('vault:v0:abc'))->versionMaitresse());
    }
}
