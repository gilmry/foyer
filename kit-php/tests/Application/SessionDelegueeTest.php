<?php

declare(strict_types=1);

namespace TodoApp\Tests\Application;

use PHPUnit\Framework\TestCase;
use TodoApp\Application\Account\FermerSession;
use TodoApp\Application\Account\OuvrirSession;
use TodoApp\Application\Account\RegisterAccount;
use TodoApp\Application\Account\ResoudreSession;
use TodoApp\Application\Account\RevoquerAcces;
use TodoApp\Application\Account\TokenFingerprint;
use TodoApp\Tests\Fakes\FakeAccountStore;
use TodoApp\Tests\Fakes\FakeClock;
use TodoApp\Tests\Fakes\FakeIdGenerator;
use TodoApp\Tests\Fakes\FakeSessionStore;
use TodoApp\Tests\Fakes\FakeTokenStore;

/** Sessions de l'adaptateur vanilla en identité déléguée (ADR-005, SEC-K51). */
final class SessionDelegueeTest extends TestCase
{
    private const SECRET = 'secret-de-test-de-l-instance-32-caracteres';
    private const INACTIVITE = 7200;
    private const DUREE = 43200;

    private FakeAccountStore $comptes;
    private FakeSessionStore $sessions;
    private FakeClock $clock;
    private TokenFingerprint $empreinte;
    private string $alice;

    protected function setUp(): void
    {
        $this->comptes = new FakeAccountStore();
        $this->sessions = new FakeSessionStore();
        $this->clock = new FakeClock();
        $this->empreinte = new TokenFingerprint(self::SECRET);
        $this->alice = (new RegisterAccount($this->comptes, $this->comptes, $this->clock, new FakeIdGenerator()))
            ->execute('alice@exemple.test', 'un-mot-de-passe-long')->id();
    }

    private function ouvrir(int $inactivite = self::INACTIVITE, int $duree = self::DUREE): OuvrirSession
    {
        return new OuvrirSession($this->sessions, $this->comptes, $this->clock, $this->empreinte, $inactivite, $duree);
    }

    private function resoudre(int $inactivite = self::INACTIVITE, int $duree = self::DUREE): ResoudreSession
    {
        return new ResoudreSession($this->sessions, $this->comptes, $this->clock, $this->empreinte, $inactivite, $duree);
    }

    /** @security SEC-K51 — le navigateur porte un aléa préfixé ; la base n'en garde que l'empreinte */
    public function testOuvrirGardeLEmpreinteSeulementEtResoudreRendLeCompte(): void
    {
        $valeur = $this->ouvrir()->execute($this->alice);
        self::assertStringStartsWith(OuvrirSession::PREFIX, $valeur);
        self::assertNotSame(OuvrirSession::PREFIX, $valeur, "la valeur porte le tirage du générateur");
        self::assertSame([$this->empreinte->of($valeur)], array_keys($this->sessions->sessions));
        self::assertStringNotContainsString($valeur, serialize($this->sessions->sessions));
        self::assertNotSame($valeur, $this->ouvrir()->execute($this->alice));
        self::assertSame($this->alice, $this->resoudre()->execute($valeur));
    }

    /** @security SEC-K51 — inactive depuis `session_idle` : refusée et supprimée ; l'usage la prolonge */
    public function testSessionInactiveRefuseeEtSupprimee(): void
    {
        $valeur = $this->ouvrir()->execute($this->alice);
        $this->clock->advance('+' . self::INACTIVITE . ' seconds');
        self::assertSame($this->alice, $this->resoudre()->execute($valeur), 'à la limite, encore valide');
        $this->clock->advance('+' . self::INACTIVITE . ' seconds');
        self::assertSame($this->alice, $this->resoudre()->execute($valeur), 'l\'usage repousse l\'inactivité');
        $this->clock->advance('+' . (self::INACTIVITE + 1) . ' seconds');
        self::assertNull($this->resoudre()->execute($valeur));
        self::assertSame([], $this->sessions->sessions);
    }

    /** @security SEC-K51 — ouverte depuis `session_max` : refusée et supprimée, même utilisée sans cesse */
    public function testSessionTropAncienneRefusee(): void
    {
        $valeur = $this->ouvrir()->execute($this->alice);
        $this->clock->advance('+' . self::DUREE . ' seconds');
        self::assertSame($this->alice, $this->resoudre(self::DUREE * 2)->execute($valeur), 'à la limite, encore valide');
        $this->clock->advance('+1 seconds');
        self::assertNull($this->resoudre(self::DUREE * 2)->execute($valeur));
        self::assertSame([], $this->sessions->sessions);
    }

    /** @security SEC-K51 SEC-K48 — ouverte avant la révocation des sessions du compte : refusée ; une session ouverte après vit */
    public function testSessionAnterieureALaRevocationRefusee(): void
    {
        $memeSeconde = $this->ouvrir()->execute($this->alice);
        (new RevoquerAcces(new FakeTokenStore(), $this->comptes, $this->clock))->execute($this->alice);
        self::assertNull($this->resoudre()->execute($memeSeconde), 'ouverte dans la seconde de la révocation : refusée');
        $avant = $this->ouvrir()->execute($this->alice);
        $this->clock->advance('+10 seconds');
        (new RevoquerAcces(new FakeTokenStore(), $this->comptes, $this->clock))->execute($this->alice);
        self::assertNull($this->resoudre()->execute($avant));
        self::assertSame([], $this->sessions->sessions);
        $this->clock->advance('+1 seconds');
        $apres = $this->ouvrir()->execute($this->alice);
        self::assertSame($this->alice, $this->resoudre()->execute($apres));
    }

    /** @security SEC-K51 SEC-K49 — le compte ne se lit plus (effacé) : la session n'ouvre plus rien */
    public function testCompteEffaceSessionRefusee(): void
    {
        $valeur = $this->ouvrir()->execute($this->alice);
        $this->comptes->delete($this->alice);
        self::assertNull($this->resoudre()->execute($valeur));
        self::assertSame([], $this->sessions->sessions);
    }

    /** @security SEC-K51 — un jeton porteur ne s'émet que depuis une session de moins de cinq minutes */
    public function testSessionRecentePourEmettreUnJeton(): void
    {
        $valeur = $this->ouvrir()->execute($this->alice);
        $this->clock->advance('+300 seconds');
        self::assertSame($this->alice, $this->resoudre()->execute($valeur, true));
        $this->clock->advance('+1 seconds');
        self::assertNull($this->resoudre()->execute($valeur, true));
        self::assertSame($this->alice, $this->resoudre()->execute($valeur), 'la session elle-même reste ouverte');
    }

    /** @negative — absente, mal préfixée, trop longue, inconnue, ou d'une autre instance : aucune session */
    public function testValeursRefusees(): void
    {
        $valeur = $this->ouvrir()->execute($this->alice);
        $ailleurs = new ResoudreSession($this->sessions, $this->comptes, $this->clock, new TokenFingerprint(str_repeat('b', 32)),
            self::INACTIVITE, self::DUREE);
        self::assertNull($ailleurs->execute($valeur));
        self::assertNull($this->resoudre()->execute(null));
        self::assertNull($this->resoudre()->execute(substr($valeur, strlen(OuvrirSession::PREFIX))));
        $this->sessions->add($this->empreinte->of('kit_' . 'x'), $this->alice, $this->clock->now()->getTimestamp());
        self::assertNull($this->resoudre()->execute('kit_x'), 'un jeton porteur n\'est pas une session');
        $longue = OuvrirSession::PREFIX . str_repeat('a', 252);
        $this->sessions->add($this->empreinte->of($longue), $this->alice, $this->clock->now()->getTimestamp());
        self::assertNull($this->resoudre()->execute($longue));
        $limite = OuvrirSession::PREFIX . str_repeat('a', 251);
        $this->sessions->add($this->empreinte->of($limite), $this->alice, $this->clock->now()->getTimestamp());
        self::assertSame($this->alice, $this->resoudre()->execute($limite), '256 caractères : encore lue');
        self::assertNull($this->resoudre()->execute(OuvrirSession::PREFIX . 'inconnue'));
        self::assertSame($this->alice, $this->resoudre()->execute($valeur));
    }

    /** @security SEC-K51 — la déconnexion détruit la session ; les autres restent */
    public function testFermerSession(): void
    {
        $a = $this->ouvrir()->execute($this->alice);
        $b = $this->ouvrir()->execute($this->alice);
        $fermer = new FermerSession($this->sessions, $this->empreinte);
        $fermer->execute($a);
        self::assertNull($this->resoudre()->execute($a));
        self::assertSame($this->alice, $this->resoudre()->execute($b));
        $fermer->execute(null);
        $fermer->execute('kit_x');
        $fermer->execute(OuvrirSession::PREFIX . 'inconnue');
        self::assertCount(1, $this->sessions->sessions);
    }

    /** @negative — une valeur mal préfixée ou trop longue ne ferme rien, même si son empreinte existe */
    public function testFermerIgnoreLesValeursHorsFormat(): void
    {
        $this->sessions->add($this->empreinte->of('kit_x'), $this->alice, 0);
        $longue = OuvrirSession::PREFIX . str_repeat('a', 252);
        $this->sessions->add($this->empreinte->of($longue), $this->alice, 0);
        $limite = OuvrirSession::PREFIX . str_repeat('a', 251);
        $this->sessions->add($this->empreinte->of($limite), $this->alice, 0);
        $fermer = new FermerSession($this->sessions, $this->empreinte);
        $fermer->execute('kit_x');
        $fermer->execute($longue);
        self::assertCount(3, $this->sessions->sessions);
        $fermer->execute($limite);
        self::assertCount(2, $this->sessions->sessions);
    }

    /** @edge — ouvrir une session purge les sessions inactives ou trop anciennes, pas les autres */
    public function testOuvrirPurgeLesSessionsEchues(): void
    {
        $maintenant = $this->clock->now()->getTimestamp();
        $this->sessions->sessions = [
            'inactive' => ['accountId' => $this->alice, 'createdAt' => $maintenant, 'lastSeenAt' => $maintenant - self::INACTIVITE - 1],
            'ancienne' => ['accountId' => $this->alice, 'createdAt' => $maintenant - self::DUREE - 1, 'lastSeenAt' => $maintenant],
            'limite' => ['accountId' => $this->alice, 'createdAt' => $maintenant - self::DUREE, 'lastSeenAt' => $maintenant - self::INACTIVITE],
        ];
        $valeur = $this->ouvrir()->execute($this->alice);
        self::assertEqualsCanonicalizing(['limite', $this->empreinte->of($valeur)], array_keys($this->sessions->sessions));
    }
}
