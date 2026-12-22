<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PHPUnit\Framework\TestCase;
use TodoApp\Config;

/** Défauts sûrs de la configuration (ADR-001 §3). */
final class ConfigTest extends TestCase
{
    private string $root;

    protected function setUp(): void
    {
        $this->root = sys_get_temp_dir() . '/kit-config-' . bin2hex(random_bytes(4));
        mkdir($this->root . '/src', 0700, true);
        putenv('KIT_REGISTRATION');
        putenv('KIT_CONFIG');
    }

    protected function tearDown(): void
    {
        putenv('KIT_REGISTRATION');
        @rmdir($this->root . '/src');
        @rmdir($this->root);
    }

    /** @security SEC-K09 — sans configuration, l'inscription est fermée et aucun secret n'est fourni */
    public function testRegistrationIsClosedAndSecretEmptyByDefault(): void
    {
        $config = Config::load($this->root);
        self::assertSame('closed', $config['registration']);
        self::assertSame('', $config['secret']);
    }

    /** @negative SEC-K09 — une valeur d'inscription inconnue est refusée, pas interprétée */
    public function testUnknownRegistrationValueIsRefused(): void
    {
        putenv('KIT_REGISTRATION=oui');
        $this->expectException(\RuntimeException::class);
        Config::load($this->root);
    }

    /** @security SEC-K09 — aucune migration ne pose de compte (un mot de passe connu de tous finirait en production) */
    public function testNoMigrationCreatesAnAccount(): void
    {
        $migrations = glob(dirname(__DIR__, 2) . '/database/migrations/*/*.up.sql') ?: [];
        self::assertNotSame([], $migrations);
        foreach ($migrations as $migration) {
            self::assertDoesNotMatchRegularExpression('/insert\s+into\s+`?(accounts|access_tokens)`?/i', (string) file_get_contents($migration), basename($migration));
        }
    }
}
