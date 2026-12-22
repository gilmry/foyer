<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PDOException;
use PHPUnit\Framework\TestCase;
use RuntimeException;
use TodoApp\Adapter\Migration\Cloisonnement;
use TodoApp\Adapter\Todo\BarriereDeLigne;
use TodoApp\Domain\Todo\OwnershipViolationException;
use TodoApp\Domain\Todo\Todo;
use TodoApp\Domain\Todo\TodoRepository;

require_once dirname(__DIR__, 2) . '/harness/barriere_de_ligne.php';

/** Seconde barrière (ADR-004 du kit) : lecture statique des migrations (R1) et pose du contexte par le port. */
final class BarriereDeLigneTest extends TestCase
{
    private const VUE = "CREATE SQL SECURITY DEFINER VIEW t AS\n  SELECT id, owner_id FROM t_lignes\n"
        . "  WHERE owner_id = (SELECT c.owner_id FROM ctx c WHERE c.connexion = CONNECTION_ID())\n  WITH CASCADED CHECK OPTION;\n";

    /** @param array<string,string> $fichiers */
    private static function constats(array $fichiers): array
    {
        $dossier = sys_get_temp_dir() . '/kit-r1-' . bin2hex(random_bytes(4));
        mkdir($dossier);
        try {
            foreach ($fichiers as $nom => $sql) {
                file_put_contents("$dossier/$nom.up.sql", $sql);
            }

            return barriere_de_ligne_constats($dossier);
        } finally {
            array_map('unlink', glob("$dossier/*") ?: []);
            rmdir($dossier);
        }
    }

    private static function migrationsDuKit(): array
    {
        return barriere_de_ligne_constats(dirname(__DIR__, 2) . '/database/migrations/pending');
    }

    /** @security SEC-K39 — les migrations du kit : chaque table à propriétaire est derrière une vue DEFINER, CHECK OPTION, liée à la connexion */
    public function testSecurityK39LesMigrationsDuKitTiennentLaBarriere(): void
    {
        self::assertSame([], self::migrationsDuKit());
    }

    /** @negative SEC-K39 — une table à propriétaire sans vue, créée ou rendue propriétaire par ALTER, rougit */
    public function testNegativeK39TableAProprietaireSansVue(): void
    {
        self::assertSame(["R1: la table à propriétaire « t » n'est derrière aucune vue filtrante (ADR-004)"],
            self::constats(['0001' => "CREATE TABLE t (\n  id INT NOT NULL,\n  owner_id VARCHAR(64) NOT NULL\n);\n"]));
        self::assertCount(1, self::constats(['0001' => "CREATE TABLE t (\n  id INT NOT NULL\n);\n", '0002' => "ALTER TABLE t ADD COLUMN owner_id VARCHAR(64) NOT NULL DEFAULT '';\n"]));
        self::assertSame([], self::constats(['0001' => "CREATE TABLE t (\n  id INT NOT NULL\n);\n"]));
        self::assertSame([], self::constats(['0001' => "CREATE TABLE t (\n  id INT NOT NULL,\n  owner_id INT\n);\n", '0002' => "DROP TABLE t;\n"]));
    }

    /** @negative SEC-K39 — une vue INVOKER, sans CHECK OPTION (ou LOCAL), sans filtre, ou sans CONNECTION_ID() rougit */
    public function testNegativeK39VueAffaiblie(): void
    {
        $base = "CREATE TABLE t (\n  id INT NOT NULL,\n  owner_id VARCHAR(64) NOT NULL\n);\nRENAME TABLE t TO t_lignes;\n";
        self::assertSame([], self::constats(['0001' => $base . self::VUE]));
        $cas = [
            'n\'est pas SQL SECURITY DEFINER' => str_replace('SQL SECURITY DEFINER', 'SQL SECURITY INVOKER', self::VUE),
            'n\'a pas WITH CHECK OPTION (CASCADED)' => str_replace('WITH CASCADED CHECK OPTION', 'WITH LOCAL CHECK OPTION', self::VUE),
            'ne filtre pas sur owner_id ou connexion' => str_replace('WHERE owner_id =', 'WHERE id >', str_replace('WHERE c.connexion =', 'WHERE c.pose =', self::VUE)),
            'n\'est pas liée à CONNECTION_ID()' => str_replace('CONNECTION_ID()', '42', self::VUE),
        ];
        foreach ($cas as $defaut => $vue) {
            self::assertContains("R1: la vue « t » sur « t_lignes » $defaut (ADR-004)", self::constats(['0001' => $base . $vue]), $defaut);
        }
        self::assertSame([], self::constats(['0001' => $base . self::VUE . "DROP VIEW t;\nCREATE SQL SECURITY DEFINER VIEW t AS SELECT id FROM autre WHERE owner_id = 1 WITH CHECK OPTION;\n", '0002' => "DROP TABLE t_lignes;\n"]));
        self::assertNotSame([], self::constats(['0001' => $base . self::VUE . "DROP VIEW t;\n"]));
    }

    /** @security SEC-K39 — le port pose le propriétaire de la connexion avant l'opération et le retire après, même en erreur */
    public function testSecurityK39LePortPoseEtRetireLeContexte(): void
    {
        $journal = [];
        $interieur = new class ($journal) implements TodoRepository {
            /** @param list<string> $journal */
            public function __construct(private array &$journal)
            {
            }

            public function find(string $ownerId, string $id): ?Todo
            {
                $this->journal[] = "find:$ownerId";

                return null;
            }

            public function findAll(string $ownerId, int $limit, int $offset = 0): array
            {
                $this->journal[] = "findAll:$ownerId:$limit:$offset";

                return [];
            }

            public function save(string $ownerId, Todo $todo): void
            {
                $this->journal[] = "save:$ownerId";
                if ($todo->title() === 'doublon') {
                    throw new RuntimeException('flush', 0, new PDOException('duplicate', 0));
                }
                if ($todo->title() === 'autre') {
                    throw new RuntimeException('autre erreur');
                }
            }

            public function delete(string $ownerId, string $id): void
            {
                $this->journal[] = "delete:$ownerId";
            }

            public function deleteAllOf(string $ownerId): int
            {
                $this->journal[] = "deleteAllOf:$ownerId";

                return 3;
            }
        };
        $barriere = new BarriereDeLigne($interieur, static function (string $sql, array $p) use (&$journal): void {
            $journal[] = (str_starts_with($sql, 'INSERT INTO mon_contexte (connexion, owner_id, pose_a) VALUES (CONNECTION_ID(), ?, UNIX_TIMESTAMP())') ? 'poser' : $sql) . ':' . implode(',', $p);
        });
        self::assertNull($barriere->find('A', 'x'));
        self::assertSame([], $barriere->findAll('B', 7, 2));
        self::assertSame(3, $barriere->deleteAllOf('C'));
        $barriere->delete('D', 'x');
        $now = new \DateTimeImmutable();
        $barriere->save('E', new Todo('x', 'E', 'ok', false, $now, $now));
        $r = 'DELETE FROM mon_contexte:';
        self::assertSame([$r, 'poser:A', 'find:A', $r, $r, 'poser:B', 'findAll:B:7:2', $r, $r, 'poser:C', 'deleteAllOf:C', $r,
            $r, 'poser:D', 'delete:D', $r, $r, 'poser:E', 'save:E', $r], $journal);

        $journal = [];
        try {
            $barriere->save('E', new Todo('x', 'E', 'autre', false, $now, $now));
            self::fail('erreur avalée');
        } catch (RuntimeException $e) {
            self::assertSame('autre erreur', $e->getMessage());
        }
        self::assertSame([$r, 'poser:E', 'save:E', $r], $journal, 'le contexte est retiré même en erreur');
    }

    /** @security SEC-K39 — la ligne d'un autre, invisible par la vue, refusée par la clé primaire : c'est une écriture au nom d'un autre */
    public function testSecurityK39DoublonCommeViolationDePropriete(): void
    {
        $barriere = new BarriereDeLigne(new class implements TodoRepository {
            public function find(string $ownerId, string $id): ?Todo
            {
                return null;
            }

            public function findAll(string $ownerId, int $limit, int $offset = 0): array
            {
                return [];
            }

            public function save(string $ownerId, Todo $todo): void
            {
                $code = $todo->title() === 'doublon' ? '23000' : 'HY000';
                $pdo = new PDOException('base');
                (new \ReflectionProperty(\Exception::class, 'code'))->setValue($pdo, $code);
                if ($todo->title() === 'propriete') {
                    throw new OwnershipViolationException();
                }
                throw new RuntimeException('enveloppe', 0, new RuntimeException('milieu', 0, $pdo));
            }

            public function delete(string $ownerId, string $id): void
            {
            }

            public function deleteAllOf(string $ownerId): int
            {
                return 0;
            }
        }, static function (): void {
        });
        $now = new \DateTimeImmutable();
        foreach (['doublon' => OwnershipViolationException::class, 'propriete' => OwnershipViolationException::class, 'autre' => RuntimeException::class] as $titre => $attendue) {
            try {
                $barriere->save('A', new Todo('x', 'A', $titre, false, $now, $now));
                self::fail($titre);
            } catch (\Throwable $e) {
                self::assertSame($attendue, $e::class, $titre);
            }
        }
    }

    /** @negative SEC-K39 — GRANT ne lie pas ses identifiants : un compte ou un hôte hors de l'alphabet est refusé avant toute requête */
    public function testNegativeK39CompteInvalidePourGrant(): void
    {
        $pdo = new \PDO('sqlite::memory:');
        foreach ([["kit_app'@'%' WITH GRANT OPTION; --", '%'], ['kit app', '%'], ['', '%'], ['kit_app', "%' OR 1"], ['kit_app', '']] as [$compte, $hote]) {
            try {
                Cloisonnement::accorder($pdo, $compte, $hote);
                self::fail("accepté : $compte@$hote");
            } catch (\InvalidArgumentException) {
                self::addToAssertionCount(1);
            }
        }
    }
}
