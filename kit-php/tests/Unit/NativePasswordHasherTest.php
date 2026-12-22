<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PHPUnit\Framework\TestCase;
use TodoApp\Adapter\Account\NativePasswordHasher;

final class NativePasswordHasherTest extends TestCase
{
    /** @security SEC-K01 — hachage salé, vérifiable, jamais le clair */
    public function testHashVerifies(): void
    {
        $hasher = new NativePasswordHasher();
        $hash = $hasher->hash('un-mot-de-passe-long');
        self::assertStringStartsWith('$argon2id$v=19$m=19456,t=2,p=1$', $hash);
        self::assertFalse($hasher->needsRehash($hash));
        self::assertStringNotContainsString('un-mot-de-passe-long', $hash);
        self::assertNotSame($hash, $hasher->hash('un-mot-de-passe-long'));
        self::assertTrue($hasher->verify($hash, 'un-mot-de-passe-long'));
        self::assertFalse($hasher->verify($hash, 'un-mot-de-passe-lonG'));
        self::assertFalse($hasher->verify($hash, ''));
    }

    /** @security SEC-K01 — un ancien hachage bcrypt se vérifie encore, et doit être rehaché en Argon2id */
    public function testAncienBcryptVerifieEtARehacher(): void
    {
        $hasher = new NativePasswordHasher();
        $ancien = password_hash('un-mot-de-passe-long', PASSWORD_BCRYPT, ['cost' => 4]);
        self::assertTrue($hasher->verify($ancien, 'un-mot-de-passe-long'));
        self::assertFalse($hasher->verify($ancien, 'un-autre'));
        self::assertTrue($hasher->needsRehash($ancien));
        $faible = password_hash('x', PASSWORD_ARGON2ID, ['memory_cost' => 1024, 'time_cost' => 1, 'threads' => 1]);
        self::assertTrue($hasher->needsRehash($faible));
        $long = str_repeat('é', 60);
        $prehache = password_hash(base64_encode(hash('sha512', $long, true)), PASSWORD_BCRYPT, ['cost' => 4]);
        self::assertTrue($hasher->verify($prehache, $long), 'pré-hachage bcrypt de Symfony au-delà de 72 octets');
    }

    /** @edge — au-delà de 72 octets, bcrypt tronquerait : le pré-hachage distingue encore */
    public function testLongPasswordsAreNotTruncated(): void
    {
        $hasher = new NativePasswordHasher();
        $long = str_repeat('a', 80);
        $hash = $hasher->hash($long);
        self::assertTrue($hasher->verify($hash, $long));
        self::assertFalse($hasher->verify($hash, str_repeat('a', 79) . 'b'));
    }
}
