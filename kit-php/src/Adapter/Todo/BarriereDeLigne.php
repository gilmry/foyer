<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Todo;

use Closure;
use Doctrine\ORM\EntityManagerInterface;
use PDO;
use PDOException;
use Throwable;
use TodoApp\Domain\Todo\OwnershipViolationException;
use TodoApp\Domain\Todo\Todo;
use TodoApp\Domain\Todo\TodoRepository;

/**
 * Seconde barrière du cloisonnement (ADR-004 du kit, SEC-K39). La table des tâches est privée ;
 * l'application passe par la vue `todos`, qui ne rend que les lignes du propriétaire posé par SA
 * connexion. Ce décorateur du port pose ce propriétaire (celui que le port reçoit déjà) au début de
 * chaque opération, sur la connexion de l'adaptateur, et le retire en sortie, même en cas d'erreur.
 * Une requête de l'adaptateur qui oublierait son filtre `owner_id` ne verrait donc que les lignes du
 * propriétaire courant. Le port ne change pas.
 */
final class BarriereDeLigne implements TodoRepository
{
    private const POSER = 'INSERT INTO mon_contexte (connexion, owner_id, pose_a) VALUES (CONNECTION_ID(), ?, UNIX_TIMESTAMP())';
    private const RETIRER = 'DELETE FROM mon_contexte';

    /** @param Closure(string, list<string>):void $executer exécute un ordre sur LA connexion de l'adaptateur */
    public function __construct(private readonly TodoRepository $interieur, private readonly Closure $executer)
    {
    }

    public static function pdo(TodoRepository $interieur, PDO $db): self
    {
        return new self($interieur, static function (string $sql, array $parametres) use ($db): void {
            $db->prepare($sql)->execute($parametres);
        });
    }

    public static function doctrine(TodoRepository $interieur, EntityManagerInterface $em): self
    {
        return new self($interieur, static function (string $sql, array $parametres) use ($em): void {
            $em->getConnection()->executeStatement($sql, $parametres);
        });
    }

    public function find(string $ownerId, string $id): ?Todo
    {
        return $this->sous($ownerId, fn (): ?Todo => $this->interieur->find($ownerId, $id));
    }

    public function findAll(string $ownerId, int $limit, int $offset = 0): array
    {
        return $this->sous($ownerId, fn (): array => $this->interieur->findAll($ownerId, $limit, $offset));
    }

    public function save(string $ownerId, Todo $todo): void
    {
        $this->sous($ownerId, function () use ($ownerId, $todo): void {
            try {
                $this->interieur->save($ownerId, $todo);
            } catch (OwnershipViolationException $e) {
                throw $e;
            } catch (Throwable $e) {
                // La ligne d'un autre est invisible par la vue : l'adaptateur croit l'insérer et la
                // clé primaire de la table privée la refuse (23000). C'est une écriture au nom d'un autre.
                if (self::doublon($e)) {
                    throw new OwnershipViolationException();
                }
                throw $e;
            }
        });
    }

    public function delete(string $ownerId, string $id): void
    {
        $this->sous($ownerId, fn () => $this->interieur->delete($ownerId, $id));
    }

    public function deleteAllOf(string $ownerId): int
    {
        return $this->sous($ownerId, fn (): int => $this->interieur->deleteAllOf($ownerId));
    }

    /**
     * @template T
     * @param callable():T $operation
     * @return T
     */
    private function sous(string $ownerId, callable $operation): mixed
    {
        ($this->executer)(self::RETIRER, []);
        ($this->executer)(self::POSER, [$ownerId]);
        try {
            return $operation();
        } finally {
            ($this->executer)(self::RETIRER, []);
        }
    }

    private static function doublon(Throwable $e): bool
    {
        for ($cause = $e; $cause !== null; $cause = $cause->getPrevious()) {
            if ($cause instanceof PDOException && (string) $cause->getCode() === '23000') {
                return true;
            }
        }

        return false;
    }
}
