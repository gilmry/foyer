<?php

declare(strict_types=1);

namespace TodoApp\Tests\Application;

use PHPUnit\Framework\TestCase;
use TodoApp\Application\Protection\EffacerPersonne;
use TodoApp\Application\Protection\ProtectedTodoRepository;
use TodoApp\Application\Protection\Protecteur;
use TodoApp\Application\Protection\ProtegerExistant;
use TodoApp\Application\Protection\ReenvelopperCles;
use TodoApp\Application\Protection\RenouvelerCles;
use TodoApp\Application\Todo\CreateTodo;
use TodoApp\Application\Todo\ListTodos;
use TodoApp\Domain\Account\Account;
use TodoApp\Domain\Protection\ChiffrementIndisponibleException;
use TodoApp\Domain\Protection\ChiffrementIntegriteException;
use TodoApp\Domain\Protection\CleDonnees;
use TodoApp\Domain\Protection\CoffreDeCles;
use TodoApp\Domain\Todo\Todo;
use TodoApp\Tests\Fakes\FakeAccountStore;
use TodoApp\Tests\Fakes\FakeChiffreur;
use TodoApp\Tests\Fakes\FakeClock;
use TodoApp\Tests\Fakes\FakeCoffreDeCles;
use TodoApp\Tests\Fakes\FakeCurrentUser;
use TodoApp\Tests\Fakes\FakeIdGenerator;
use TodoApp\Tests\Fakes\FakeTodoRepository;

/** Protection par personne (ADR-002 du kit) : décorateur du port, effacement, réenveloppe. */
final class ProtectionTest extends TestCase
{
    private FakeTodoRepository $stockage;
    private FakeCoffreDeCles $coffre;
    private FakeChiffreur $chiffreur;
    private FakeIdGenerator $ids;
    private ProtectedTodoRepository $todos;

    protected function setUp(): void
    {
        $this->stockage = new FakeTodoRepository();
        $this->coffre = new FakeCoffreDeCles();
        $this->chiffreur = new FakeChiffreur();
        $this->ids = new FakeIdGenerator();
        $this->todos = $this->proteger();
    }

    /** Un dépôt protégé neuf, comme une nouvelle requête : aucune clé ouverte d'avance. */
    private function proteger(bool $actif = true): ProtectedTodoRepository
    {
        $p = $actif
            ? new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock())
            : Protecteur::clair($this->ids, new FakeClock());

        return new ProtectedTodoRepository($this->stockage, $p);
    }

    private function creer(string $owner, string $titre): string
    {
        return (new CreateTodo($this->todos, new FakeClock(), $this->ids, new FakeCurrentUser($owner)))
            ->execute(['title' => $titre])->id();
    }

    private function brut(string $owner, string $id): string
    {
        return (string) $this->stockage->find($owner, $id)?->title();
    }

    /** @happy — le libellé est chiffré dans le stockage et relu en clair par son propriétaire */
    public function testTitleIsStoredEncryptedAndReadBack(): void
    {
        $id = $this->creer('compte-a', 'appeler le notaire');

        self::assertStringStartsWith('pp1:', $this->brut('compte-a', $id));
        self::assertStringNotContainsString('notaire', $this->brut('compte-a', $id));
        self::assertSame('appeler le notaire', $this->proteger()->find('compte-a', $id)?->title());
        self::assertCount(1, $this->coffre->cles, 'une clé par personne, pas par tâche');
    }

    /** @security SEC-K40 — chaque personne a sa clé : deux personnes, deux clés, aucune partagée */
    public function testEachPersonHasOwnKey(): void
    {
        $a = $this->creer('compte-a', 'titre a');
        $b = $this->creer('compte-b', 'titre b');
        $this->creer('compte-a', 'second titre a');

        self::assertCount(2, $this->coffre->cles);
        $cleA = explode(':', $this->brut('compte-a', $a))[1];
        $cleB = explode(':', $this->brut('compte-b', $b))[1];
        self::assertNotSame($cleA, $cleB);
        self::assertSame('compte-a', $this->coffre->cles[$cleA]['personne']);
    }

    /** @security SEC-K40 — un chiffré copié sur une autre tâche (autre contexte) ne se déchiffre pas */
    public function testCiphertextIsBoundToItsRow(): void
    {
        $a = $this->creer('compte-a', 'secret');
        $b = $this->creer('compte-a', 'autre');
        $copie = $this->stockage->find('compte-a', $b);
        self::assertNotNull($copie);
        $this->stockage->save('compte-a', new Todo($b, 'compte-a', $this->brut('compte-a', $a), false, $copie->createdAt(), $copie->updatedAt()));

        $this->expectException(ChiffrementIntegriteException::class);
        $this->proteger()->find('compte-a', $b);
    }

    /** @security SEC-K40 — la clé d'une personne ne s'ouvre pas pour une autre personne */
    public function testKeyOfAnotherPersonIsNotFound(): void
    {
        $a = $this->creer('compte-a', 'secret');
        $brut = $this->brut('compte-a', $a);
        // B tente de faire lire à l'application un chiffré dont la clé est celle de A.
        $b = $this->creer('compte-b', 'leurre');
        $t = $this->stockage->find('compte-b', $b);
        self::assertNotNull($t);
        $this->stockage->save('compte-b', new Todo($b, 'compte-b', $brut, false, $t->createdAt(), $t->updatedAt()));

        self::assertNull($this->proteger()->find('compte-b', $b), 'la clé de A est introuvable pour B');
    }

    /** @edge — une valeur claire héritée (rétrofit) se lit telle quelle, et se protège à sa prochaine écriture */
    public function testLegacyClearValueIsReadThenProtected(): void
    {
        $now = new \DateTimeImmutable('2026-01-01T00:00:00+00:00');
        $this->stockage->save('compte-a', new Todo('ancien', 'compte-a', 'libellé hérité', false, $now, $now));

        $lu = $this->todos->find('compte-a', 'ancien');
        self::assertSame('libellé hérité', $lu?->title());
        $this->todos->save('compte-a', $lu->toggled($now));
        self::assertStringStartsWith('pp1:', $this->brut('compte-a', 'ancien'));
    }

    /** @edge — une requête ouvre chaque clé une fois, quel que soit le nombre de tâches lues */
    public function testKeyIsUnwrappedOncePerRequest(): void
    {
        foreach (['un', 'deux', 'trois'] as $t) {
            $this->creer('compte-a', $t);
        }
        $this->chiffreur->desenveloppements = 0;

        $liste = (new ListTodos($this->proteger(), new FakeCurrentUser('compte-a')))->execute();
        self::assertCount(3, $liste);
        self::assertSame(1, $this->chiffreur->desenveloppements);
    }

    /** @security SEC-K41 — service de clés coupé : 503 (exception), jamais le chiffré ni un clair servi */
    public function testUnavailableKeyServiceRefuses(): void
    {
        $id = $this->creer('compte-a', 'secret');
        $this->chiffreur->coupe = true;

        $this->expectException(ChiffrementIndisponibleException::class);
        $this->proteger()->find('compte-a', $id);
    }

    /** @security SEC-K41 — instance repassée en `clair` : une valeur protégée n'est jamais servie, 503 */
    public function testClearModeRefusesProtectedValue(): void
    {
        $id = $this->creer('compte-a', 'secret');

        $this->expectException(ChiffrementIndisponibleException::class);
        $this->proteger(false)->find('compte-a', $id);
    }

    /** @negative — en `clair`, le libellé est écrit tel quel et aucun coffre n'est touché */
    public function testClearModeWritesClear(): void
    {
        $this->todos = $this->proteger(false);
        $id = $this->creer('compte-a', 'libre');

        self::assertSame('libre', $this->brut('compte-a', $id));
        self::assertSame([], $this->coffre->cles);
    }

    /** @negative — la protection par personne sans chiffreur ni coffre ne se construit pas */
    public function testActiveProtectionRequiresKeyService(): void
    {
        $this->expectException(\LogicException::class);
        new Protecteur(true, null, null, $this->ids, new FakeClock());
    }

    /** @negative — une valeur `pp1:` mal formée est une erreur d'intégrité, pas une valeur claire */
    public function testMalformedProtectedValueIsIntegrityError(): void
    {
        $now = new \DateTimeImmutable();
        $this->stockage->save('compte-a', new Todo('x', 'compte-a', 'pp1:cle:%%%', false, $now, $now));

        $this->expectException(ChiffrementIntegriteException::class);
        $this->todos->find('compte-a', 'x');
    }

    /** @security SEC-K43 — une clé de données ne s'affiche ni ne se sérialise */
    public function testDataKeyIsNeverDumped(): void
    {
        $cle = new CleDonnees(str_repeat('K', 32));

        self::assertStringNotContainsString('KKKK', print_r($cle, true));
        self::assertStringNotContainsString('KKKK', var_export($cle->__debugInfo(), true));
        $this->expectException(\LogicException::class);
        serialize($cle);
    }

    /** @security SEC-K42 — effacement : clés détruites et journalisées sans personne, puis compte et tâches */
    public function testEraseDestroysKeysThenAccountAndTodos(): void
    {
        $accounts = new FakeAccountStore();
        $now = new \DateTimeImmutable('2026-01-01T00:00:00+00:00');
        $accounts->add(new Account('compte-a', 'a@exemple.test', 'h', $now));
        $accounts->add(new Account('compte-b', 'b@exemple.test', 'h', $now));
        $this->creer('compte-a', 'a1');
        $this->creer('compte-a', 'a2');
        $b = $this->creer('compte-b', 'b1');
        $sauvegarde = $this->stockage->findAll('compte-a', 10)[0];

        $protecteur = new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock($now));
        $bilan = (new EffacerPersonne($accounts, new ProtectedTodoRepository($this->stockage, $protecteur), $protecteur))->execute('compte-a');

        self::assertSame(['cles' => 1, 'taches' => 2, 'compte' => true], $bilan);
        self::assertNull($accounts->findById('compte-a'));
        self::assertSame([], $this->stockage->findAll('compte-a', 10));
        self::assertCount(1, $this->coffre->journal);
        $entree = array_values($this->coffre->journal)[0];
        self::assertSame(CoffreDeCles::MOTIF_EFFACEMENT, $entree['motif']);
        self::assertStringNotContainsString('compte-a', serialize($this->coffre->journal));
        self::assertEquals($now->modify('+' . EffacerPersonne::RETENTION_JOURNAL_S . ' seconds'), $entree['fin'], 'échéance de purge du journal');
        // L'autre personne est intacte.
        self::assertSame('b1', $this->proteger()->find('compte-b', $b)?->title());

        // La tâche restaurée d'une sauvegarde de la base métier ne se relit plus : sa clé n'existe plus.
        $this->stockage->save('compte-a', $sauvegarde);
        self::assertNull($this->proteger()->find('compte-a', $sauvegarde->id()));
        self::assertSame([], $this->proteger()->findAll('compte-a', 10));
    }

    /** @security SEC-K42 — une sauvegarde du coffre restaurée est corrigée par le rejeu du journal */
    public function testReplayJournalDestroysRestoredKeys(): void
    {
        $id = $this->creer('compte-a', 'a1');
        $sauvegarde = $this->coffre->cles;
        $p = new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock());
        $p->detruireTout('compte-a', CoffreDeCles::MOTIF_EFFACEMENT, 60);
        $this->coffre->cles = $sauvegarde;

        self::assertSame(1, $this->coffre->rejouerJournal());
        self::assertSame(0, $this->coffre->rejouerJournal(), 'rejouable');
        $this->stockage->save('compte-a', $this->stockage->find('compte-a', $id));
        self::assertNull($this->proteger()->find('compte-a', $id));
    }

    /** @security SEC-K44 — rotation : tout est réenveloppé sous la version courante, et se relit */
    public function testRewrapMovesEveryKeyToCurrentVersion(): void
    {
        $a = $this->creer('compte-a', 'a1');
        $this->creer('compte-b', 'b1');
        $this->chiffreur->tourner();

        $bilan = (new ReenvelopperCles($this->chiffreur, $this->coffre))->execute();
        self::assertSame(['cles' => 2, 'reenveloppees' => 2, 'min' => 2, 'max' => 2], $bilan);
        self::assertSame('a1', $this->proteger()->find('compte-a', $a)?->title());

        $encore = (new ReenvelopperCles($this->chiffreur, $this->coffre))->execute();
        self::assertSame(['cles' => 2, 'reenveloppees' => 0, 'min' => 2, 'max' => 2], $encore, 'rejouable');
    }

    /** @security SEC-K44 — une clé détruite pendant la réenveloppe n'est pas ressuscitée */
    public function testRewrapDoesNotResurrectDestroyedKey(): void
    {
        $this->creer('compte-a', 'a1');
        $cle = $this->coffre->lot(null, 1)[0][1];
        $this->chiffreur->tourner();
        $this->coffre->detruireTout('compte-a', CoffreDeCles::MOTIF_EFFACEMENT, new \DateTimeImmutable(), 0);

        self::assertFalse($this->coffre->remplacerEnveloppe('compte-a', $cle->id, $cle->enveloppee, $this->chiffreur->reenvelopper($cle->enveloppee)));
        self::assertSame([], $this->coffre->cles);
    }

    /** @security SEC-K47 — renew-keys : nouvelle clé, tâches réécrites dessous, PUIS anciennes clés détruites (compromission), sans donnée personnelle */
    public function testRenewKeysRewritesThenDestroysOldKeys(): void
    {
        $a1 = $this->creer('compte-a', 'a1');
        $a2 = $this->creer('compte-a', 'a2');
        $b = $this->creer('compte-b', 'b1');
        $ancienne = $this->coffre->active('compte-a')?->id;
        $avant = $this->brut('compte-a', $a1);
        $this->stockage->save('compte-a', new Todo('illisible', 'compte-a', 'pp1:cle-disparue:' . base64_encode('x'), false, new \DateTimeImmutable(), new \DateTimeImmutable()));

        $protecteur = new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock());
        $comptes = new FakeAccountStore();
        $bilan = (new RenouvelerCles(new ProtectedTodoRepository($this->stockage, $protecteur), $comptes, $protecteur))->execute('compte-a');

        self::assertSame(['taches' => 2, 'detruites' => 1], $bilan);
        self::assertSame([['compte-a', false]], $comptes->reecritures, 'le courriel est réécrit sous la nouvelle clé, celui-là seulement');
        $nouvelle = $this->coffre->active('compte-a')?->id;
        self::assertNotNull($nouvelle);
        self::assertNotSame($ancienne, $nouvelle);
        self::assertNull($this->coffre->trouver('compte-a', (string) $ancienne), 'ancienne clé détruite');
        self::assertSame(CoffreDeCles::MOTIF_COMPROMISSION, $this->coffre->journal[$ancienne]['motif']);
        self::assertStringNotContainsString('compte-a', serialize($this->coffre->journal));
        self::assertNotSame($avant, $this->brut('compte-a', $a1));
        self::assertStringStartsWith('pp1:' . $nouvelle . ':', $this->brut('compte-a', $a1));
        self::assertSame(['a1', 'a2'], array_map(static fn (Todo $t): string => $t->title(), $this->proteger()->findAll('compte-a', 10)));
        self::assertSame('a2', $this->proteger()->find('compte-a', $a2)?->title());
        // L'autre personne garde sa clé et ses données.
        self::assertSame('b1', $this->proteger()->find('compte-b', $b)?->title());
        self::assertCount(1, $this->coffre->journal);
    }

    /** @negative — renew-keys aux anciens standards : refusé, rien n'est touché */
    public function testRenewKeysRefusedInClearMode(): void
    {
        $protecteur = Protecteur::clair($this->ids, new FakeClock());
        $this->expectException(\LogicException::class);
        (new RenouvelerCles(new ProtectedTodoRepository($this->stockage, $protecteur), new FakeAccountStore(), $protecteur))->execute('compte-a');
    }

    /** @edge — protect-existing : seules les valeurs claires héritées sont protégées, par lots, et le rejeu ne réécrit rien */
    public function testProtectExistingProtectsLegacyValuesOnly(): void
    {
        $now = new \DateTimeImmutable('2026-01-01T00:00:00+00:00');
        $accounts = new FakeAccountStore();
        foreach (['compte-a', 'compte-b', 'compte-c'] as $c) {
            $accounts->add(new Account($c, $c . '@exemple.test', 'h', $now));
        }
        for ($i = 0; $i < 3; $i++) {
            $this->stockage->save('compte-a', new Todo("ancien-$i", 'compte-a', "hérité $i", false, $now->modify("+$i seconds"), $now));
        }
        $this->stockage->save('compte-c', new Todo('ancien-c', 'compte-c', 'hérité c', false, $now, $now));
        $deja = $this->creer('compte-a', 'déjà protégé');
        $brutDeja = $this->brut('compte-a', $deja);

        $protecteur = new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock());
        $proteger = new ProtegerExistant($accounts, new ProtectedTodoRepository($this->stockage, $protecteur), $protecteur);

        self::assertSame(['personnes' => 3, 'taches' => 4, 'courriels' => 3], $proteger->execute());
        self::assertSame([['compte-a', true], ['compte-b', true], ['compte-c', true]], $accounts->reecritures, 'seulement les courriels encore clairs');
        foreach (['ancien-0', 'ancien-1', 'ancien-2'] as $id) {
            self::assertStringStartsWith('pp1:', $this->brut('compte-a', $id));
        }
        self::assertStringStartsWith('pp1:', $this->brut('compte-c', 'ancien-c'));
        self::assertSame($brutDeja, $this->brut('compte-a', $deja), 'une valeur déjà protégée n\'est pas réécrite');
        self::assertSame('hérité 1', $this->proteger()->find('compte-a', 'ancien-1')?->title());
        self::assertSame(['personnes' => 3, 'taches' => 0, 'courriels' => 0], $proteger->execute(), 'rejouable');
    }

    /** @negative — protect-existing aux anciens standards : refusé */
    public function testProtectExistingRefusedInClearMode(): void
    {
        $protecteur = Protecteur::clair($this->ids, new FakeClock());
        $this->expectException(\LogicException::class);
        (new ProtegerExistant(new FakeAccountStore(), new ProtectedTodoRepository($this->stockage, $protecteur), $protecteur))->execute();
    }

    /** @security SEC-K40 — le contexte d'un libellé le lie à sa tâche et à son champ */
    public function testContexteDuLibelle(): void
    {
        self::assertSame('todo:t-1:title', ProtectedTodoRepository::contexte('t-1'));
    }

    /** @negative — la protection active exige le service de clés ET le coffre */
    public function testActiveProtectionRequiresKeyStore(): void
    {
        $this->expectException(\LogicException::class);
        new Protecteur(true, $this->chiffreur, null, $this->ids, new FakeClock());
    }

    /** @negative — une valeur protégée mal découpée (identifiant de clé vide, deux-points dans le chiffré) est une erreur d'intégrité */
    public function testMalformedProtectedValueParts(): void
    {
        $p = new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock());
        foreach (['pp1::QUJD', 'pp1:cle:QUJD:REVG'] as $valeur) {
            try {
                $p->lire('compte-a', 'todo:x:title', $valeur);
                self::fail("intégrité attendue pour $valeur");
            } catch (ChiffrementIntegriteException) {
                $this->addToAssertionCount(1);
            }
        }
    }

    /** @edge — plus d'un lot de tâches : reecrire parcourt tous les lots, une fois chacun */
    public function testRewriteWalksEveryBatch(): void
    {
        $now = new \DateTimeImmutable('2026-01-01T00:00:00+00:00');
        for ($i = 0; $i < ProtectedTodoRepository::LOT + 1; $i++) {
            $this->stockage->save('compte-a', new Todo("t-$i", 'compte-a', "hérité $i", false, $now->modify("+$i seconds"), $now));
        }
        self::assertSame(ProtectedTodoRepository::LOT + 1, $this->todos->reecrire('compte-a', true));
        self::assertStringStartsWith('pp1:', $this->brut('compte-a', 't-' . ProtectedTodoRepository::LOT));
    }

    /** @security SEC-K47 — après renouvellement, l'ancienne clé ne sert plus même depuis le cache de la requête, la nouvelle reste ouverte */
    public function testRenewKeysClearsOldKeysFromRequestCache(): void
    {
        $p = new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock());
        $ancien = $p->proteger('compte-a', 'todo:x:title', 'avant');
        $nouvelle = $p->renouveler('compte-a');
        $recent = $p->proteger('compte-a', 'todo:y:title', 'après');
        $p->detruireAnciennes('compte-a', $nouvelle, CoffreDeCles::MOTIF_COMPROMISSION, 60);
        $this->chiffreur->desenveloppements = 0;
        self::assertNull($p->lire('compte-a', 'todo:x:title', $ancien));
        self::assertSame('après', $p->lire('compte-a', 'todo:y:title', $recent));
        self::assertSame(0, $this->chiffreur->desenveloppements, 'la nouvelle clé reste ouverte');
    }

    /** @security SEC-K49 — le courriel se retrouve par son index aveugle : stable, propre à son contexte, jamais le clair aux nouveaux standards */
    public function testIndexAveugleDuCourriel(): void
    {
        $actif = new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock());
        $index = $actif->indexer('courriel', 'alice@exemple.test');

        self::assertStringStartsWith('vault:v1:', $index);
        self::assertStringNotContainsString('alice', $index);
        self::assertSame($index, (new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock()))->indexer('courriel', 'alice@exemple.test'), 'stable d\'une requête à l\'autre');
        self::assertNotSame($index, $actif->indexer('courriel', 'bob@exemple.test'));
        self::assertNotSame($index, $actif->indexer('autre', 'alice@exemple.test'), 'le contexte sépare les usages');
        self::assertSame([], $this->coffre->journal, 'indexer ne crée ni ne détruit aucune clé de personne');
        // Aux anciens standards, l'index EST le courriel (aucun service de clés requis).
        self::assertSame('alice@exemple.test', Protecteur::clair($this->ids, new FakeClock())->indexer('courriel', 'alice@exemple.test'));
    }

    /** @negative SEC-K41 SEC-K49 — service de clés injoignable : l'index ne se replie jamais sur le clair */
    public function testIndexIndisponibleSansRepli(): void
    {
        $this->chiffreur->coupe = true;
        $this->expectException(ChiffrementIndisponibleException::class);
        (new Protecteur(true, $this->chiffreur, $this->coffre, $this->ids, new FakeClock()))->indexer('courriel', 'alice@exemple.test');
    }
}
