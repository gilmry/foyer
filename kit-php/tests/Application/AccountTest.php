<?php

declare(strict_types=1);

namespace TodoApp\Tests\Application;

use PHPUnit\Framework\TestCase;
use TodoApp\Application\Account\IssueAccessToken;
use TodoApp\Application\Account\RegisterAccount;
use TodoApp\Application\Account\ResolveAccessToken;
use TodoApp\Application\Account\RevokeAccessToken;
use TodoApp\Application\Account\RevoquerAcces;
use TodoApp\Application\Account\TokenFingerprint;
use TodoApp\Domain\Account\AccountValidationException;
use TodoApp\Domain\Account\EmailAlreadyUsedException;
use TodoApp\Tests\Fakes\FakeAccountStore;
use TodoApp\Tests\Fakes\FakeClock;
use TodoApp\Tests\Fakes\FakeIdGenerator;
use TodoApp\Tests\Fakes\FakeTokenStore;

final class AccountTest extends TestCase
{
    private const SECRET = 'secret-de-test-de-l-instance-32-caracteres';

    private FakeAccountStore $store;
    private FakeClock $clock;
    private RegisterAccount $register;

    protected function setUp(): void
    {
        $this->store = new FakeAccountStore();
        $this->clock = new FakeClock();
        $this->register = new RegisterAccount($this->store, $this->store, $this->clock, new FakeIdGenerator());
    }

    /** @security SEC-K01 SEC-K33 — seul un hachage est persisté ; la vue ne le porte pas */
    public function testRegisterStoresOnlyAHash(): void
    {
        $account = $this->register->execute('  Alice@Exemple.test ', 'un-mot-de-passe-long');
        self::assertSame('alice@exemple.test', $account->email());
        self::assertNotSame('un-mot-de-passe-long', $account->passwordHash());
        self::assertStringNotContainsString('un-mot-de-passe-long', serialize($this->store->accounts));
        self::assertSame(['id', 'email'], array_keys($account->toView()));
    }

    /** @negative — courriel invalide, mot de passe trop court, types inattendus */
    public function testRegisterRejectsInvalidInput(): void
    {
        foreach ([['pas-un-courriel', 'un-mot-de-passe-long'], ['a@b.test', 'court'], [null, null], [['x'], 12]] as [$email, $password]) {
            try {
                $this->register->execute($email, $password);
                self::fail('AccountValidationException attendue');
            } catch (AccountValidationException $e) {
                self::assertNotSame([], $e->errors());
            }
        }
        self::assertSame([], $this->store->accounts);
    }

    /** @negative — un courriel, un compte (insensible à la casse) */
    public function testRegisterRejectsDuplicateEmail(): void
    {
        $this->register->execute('alice@exemple.test', 'un-mot-de-passe-long');
        $this->expectException(EmailAlreadyUsedException::class);
        $this->register->execute('ALICE@exemple.test', 'un-autre-mot-de-passe');
    }

    /** @security SEC-K02 SEC-K03 — le jeton en clair n'est jamais persisté ; il se résout, échoit et se révoque */
    public function testTokenLifecycle(): void
    {
        $tokens = new FakeTokenStore();
        $account = $this->register->execute('alice@exemple.test', 'un-mot-de-passe-long');
        $fingerprint = new TokenFingerprint(self::SECRET);
        $issued = (new IssueAccessToken($tokens, $this->store, $this->clock, $fingerprint))->execute($account->id());
        $token = $issued['token'];

        self::assertStringStartsWith(IssueAccessToken::PREFIX, $token);
        self::assertStringNotContainsString($token, serialize($tokens->tokens));
        self::assertArrayHasKey($fingerprint->of($token), $tokens->tokens);
        self::assertArrayNotHasKey(hash('sha256', $token), $tokens->tokens, 'empreinte HMAC, jamais SHA-256 nu');

        $resolve = new ResolveAccessToken($tokens, $this->clock, $fingerprint);
        self::assertSame($account->id(), $resolve->execute($token));
        self::assertNull($resolve->execute($token . 'x'));
        self::assertNull($resolve->execute('pas-un-jeton'));

        // Échéance.
        $this->clock->advance('+31 days');
        self::assertNull($resolve->execute($token));

        // Révocation.
        $fresh = (new IssueAccessToken($tokens, $this->store, $this->clock, $fingerprint))->execute($account->id())['token'];
        self::assertSame($account->id(), $resolve->execute($fresh));
        (new RevokeAccessToken($tokens, $fingerprint))->execute($fresh);
        self::assertNull($resolve->execute($fresh));
    }

    /** @security SEC-K02 — une empreinte calculée avec la clé d'une autre instance ne résout rien */
    public function testTokenFromAnotherInstanceKeyIsRefused(): void
    {
        $tokens = new FakeTokenStore();
        $account = $this->register->execute('alice@exemple.test', 'un-mot-de-passe-long');
        $ailleurs = new TokenFingerprint(str_repeat('b', 32));
        $token = (new IssueAccessToken($tokens, $this->store, $this->clock, $ailleurs))->execute($account->id())['token'];

        self::assertNull((new ResolveAccessToken($tokens, $this->clock, new TokenFingerprint(self::SECRET)))->execute($token));
        self::assertSame($account->id(), (new ResolveAccessToken($tokens, $this->clock, $ailleurs))->execute($token));
    }

    /** @security SEC-K11 — sans secret d'instance (ou trop court), pas d'empreinte : l'instance refuse de démarrer */
    public function testFingerprintRequiresAnInstanceSecret(): void
    {
        $this->expectException(\RuntimeException::class);
        new TokenFingerprint(str_repeat('a', 31));
    }

    /** @security SEC-K02 — chaque jeton porte le tirage du générateur : deux jetons émis diffèrent */
    public function testIssuedTokensCarryTheGeneratedSecret(): void
    {
        $tokens = new FakeTokenStore();
        $account = $this->register->execute('alice@exemple.test', 'un-mot-de-passe-long');
        $issue = new IssueAccessToken($tokens, $this->store, $this->clock, new TokenFingerprint(self::SECRET));
        $a = $issue->execute($account->id())['token'];
        $b = $issue->execute($account->id())['token'];
        self::assertNotSame($a, $b);
        self::assertGreaterThan(strlen(IssueAccessToken::PREFIX), strlen($a));
        self::assertCount(2, $tokens->tokens);
    }

    /** @edge SEC-K03 — émettre un jeton purge les jetons échus */
    public function testIssuingPurgesExpiredTokens(): void
    {
        $tokens = new FakeTokenStore();
        $fingerprint = new TokenFingerprint(self::SECRET);
        $account = $this->register->execute('alice@exemple.test', 'un-mot-de-passe-long');
        $issue = new IssueAccessToken($tokens, $this->store, $this->clock, $fingerprint);
        $vieux = $issue->execute($account->id())['token'];
        $this->clock->advance('+31 days');
        $issue->execute($account->id());
        self::assertArrayNotHasKey($fingerprint->of($vieux), $tokens->tokens);
        self::assertCount(1, $tokens->tokens);
    }

    /** @security SEC-K07 — un jeton sans le préfixe du kit, ou démesuré, n'est jamais cherché */
    public function testResolveRefusesForeignOrOversizedTokensBeforeLookup(): void
    {
        $tokens = new FakeTokenStore();
        $fingerprint = new TokenFingerprint(self::SECRET);
        $now = $this->clock->now();
        $later = $now->add(new \DateInterval('P1D'));
        $etranger = 'autre_' . str_repeat('a', 40);
        $auMax = IssueAccessToken::PREFIX . str_repeat('a', 256 - strlen(IssueAccessToken::PREFIX));
        $tropLong = $auMax . 'a';
        foreach ([$etranger, $auMax, $tropLong] as $jeton) {
            $tokens->add($fingerprint->of($jeton), 'compte-a', $now, $later);
        }
        $resolve = new ResolveAccessToken($tokens, $this->clock, $fingerprint);
        self::assertNull($resolve->execute($etranger), 'sans le préfixe du kit');
        self::assertSame('compte-a', $resolve->execute($auMax), '256 octets : admis');
        self::assertNull($resolve->execute($tropLong), '257 octets : refusé');
    }

    /** @security SEC-K02 — l'empreinte est un HMAC-SHA-256 sous une clé de 32 octets dérivée par HKDF (vecteur figé) */
    public function testFingerprintMatchesAFrozenVector(): void
    {
        self::assertSame(
            '37f4c3f68c9b4ef006b6df20ea6346f75b12e71807a2ba47ee56473cbed3e879',
            (new TokenFingerprint(self::SECRET))->of('kit_vecteur'),
        );
    }

    /** @security SEC-K48 — la révocation par l'opérateur supprime TOUS les jetons du compte, et seulement les siens, et date la révocation des sessions */
    public function testRevoquerAccesSupprimeJetonsEtDateLesSessions(): void
    {
        $alice = $this->register->execute('alice@exemple.test', 'un-mot-de-passe-long');
        $bob = $this->register->execute('bob@exemple.test', 'un-mot-de-passe-long');
        $tokens = new FakeTokenStore();
        $emettre = new IssueAccessToken($tokens, $this->store, $this->clock, new TokenFingerprint(self::SECRET));
        $emettre->execute($alice->id());
        $emettre->execute($alice->id());
        $jetonBob = $emettre->execute($bob->id());
        self::assertNull($this->store->findById($alice->id())?->sessionsRevoqueesA());

        $revoques = (new RevoquerAcces($tokens, $this->store, $this->clock))->execute($alice->id());

        self::assertSame(2, $revoques);
        self::assertCount(1, $tokens->tokens, 'les jetons de Bob restent');
        self::assertSame($bob->id(), (new ResolveAccessToken($tokens, $this->clock, new TokenFingerprint(self::SECRET)))->execute($jetonBob['token']));
        self::assertSame($this->clock->now()->getTimestamp(), $this->store->findById($alice->id())?->sessionsRevoqueesA());
        self::assertNull($this->store->findById($bob->id())?->sessionsRevoqueesA());
    }
}
