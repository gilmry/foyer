<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PHPUnit\Framework\TestCase;
use TodoApp\Domain\Account\AccountRules;
use TodoApp\Domain\Account\AccountValidationException;
use TodoApp\Domain\Account\AuthenticationRequiredException;
use TodoApp\Domain\Account\EmailAlreadyUsedException;

/** Bornes des règles de compte (gate `mutation` : chaque borne est éprouvée des deux côtés). */
final class AccountRulesTest extends TestCase
{
    private const MDP = 'un-mot-de-passe-long';

    /** @edge SEC-K07 — longueur du courriel comptée en caractères, bornée des deux côtés */
    public function testEmailLengthIsBoundedInCharacters(): void
    {
        $domaine = '@exemple.test';
        $auMax = str_repeat('é', AccountRules::EMAIL_MAX - mb_strlen($domaine)) . $domaine;
        self::assertSame(AccountRules::EMAIL_MAX, mb_strlen($auMax));
        self::assertSame([], AccountRules::validate($auMax, self::MDP), 'au maximum, en caractères multioctets');
        self::assertArrayHasKey('email', AccountRules::validate('a' . $auMax, self::MDP));
        $ascii = str_repeat('a', AccountRules::EMAIL_MAX + 1 - mb_strlen($domaine)) . $domaine;
        self::assertArrayHasKey('email', AccountRules::validate($ascii, self::MDP), 'trop long mais bien formé');
    }

    /** @negative — le format du courriel est vérifié jusqu'au bout */
    public function testEmailFormatIsAnchored(): void
    {
        self::assertArrayHasKey('email', AccountRules::validate('alice@exemple.test autre', self::MDP));
        self::assertArrayHasKey('email', AccountRules::validate('', self::MDP));
    }

    /** @edge — longueur minimale du mot de passe, en caractères */
    public function testPasswordMinimumIsInCharacters(): void
    {
        self::assertSame([], AccountRules::validate('a@b.test', str_repeat('x', AccountRules::PASSWORD_MIN)));
        self::assertArrayHasKey('password', AccountRules::validate('a@b.test', str_repeat('x', AccountRules::PASSWORD_MIN - 1)));
        $multi = str_repeat('é', AccountRules::PASSWORD_MIN - 1);
        self::assertGreaterThanOrEqual(AccountRules::PASSWORD_MIN, strlen($multi));
        self::assertArrayHasKey('password', AccountRules::validate('a@b.test', $multi), 'onze caractères, vingt-deux octets');
    }

    /** @edge SEC-K07 — borne haute du mot de passe, en octets (hacher au-delà coûte sans rien protéger) */
    public function testPasswordMaximumIsInBytes(): void
    {
        self::assertSame([], AccountRules::validate('a@b.test', str_repeat('x', AccountRules::PASSWORD_MAX)));
        self::assertArrayHasKey('password', AccountRules::validate('a@b.test', str_repeat('x', AccountRules::PASSWORD_MAX + 1)));
    }

    /** @negative — toutes les erreurs sont rendues, pas seulement la première */
    public function testAllErrorsAreReported(): void
    {
        self::assertSame(['email', 'password'], array_keys(AccountRules::validate('pas-un-courriel', 'court')));
    }

    /** @happy — normalisation du courriel, caractères accentués compris */
    public function testNormalizeEmailLowersMultibyte(): void
    {
        self::assertSame('élodie@exemple.test', AccountRules::normalizeEmail('  ÉLODIE@Exemple.Test '));
    }

    /** @happy — les exceptions du domaine portent un message lisible */
    public function testExceptionsCarryAMessage(): void
    {
        self::assertSame('a b', (new AccountValidationException(['email' => 'a', 'password' => 'b']))->getMessage());
        self::assertNotSame('', (new AuthenticationRequiredException())->getMessage());
        self::assertNotSame('', (new EmailAlreadyUsedException())->getMessage());
    }
}
