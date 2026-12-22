<?php

declare(strict_types=1);

namespace TodoApp\Application\Protection;

use TodoApp\Domain\Todo\Todo;
use TodoApp\Domain\Todo\TodoRepository;

/**
 * Le port de persistance des tâches, protégé par personne : le libellé est chiffré sous la clé de
 * son propriétaire avant d'atteindre l'adaptateur (CQRS ou Doctrine, inchangés), et déchiffré au
 * retour. Contexte du chiffré : `todo:<id>:title`. Une tâche dont la clé est détruite n'existe plus
 * pour l'application : introuvable, absente des listes.
 */
final class ProtectedTodoRepository implements TodoRepository
{
    public function __construct(private readonly TodoRepository $inner, private readonly Protecteur $protecteur)
    {
    }

    public function find(string $ownerId, string $id): ?Todo
    {
        $todo = $this->inner->find($ownerId, $id);

        return $todo === null ? null : $this->ouvrir($ownerId, $todo);
    }

    public function findAll(string $ownerId, int $limit, int $offset = 0): array
    {
        $lisibles = [];
        foreach ($this->inner->findAll($ownerId, $limit, $offset) as $todo) {
            $ouverte = $this->ouvrir($ownerId, $todo);
            if ($ouverte !== null) {
                $lisibles[] = $ouverte;
            }
        }

        return $lisibles;
    }

    public function save(string $ownerId, Todo $todo): void
    {
        $chiffre = $this->protecteur->proteger($todo->ownerId(), self::contexte($todo->id()), $todo->title());
        $this->inner->save($ownerId, new Todo($todo->id(), $todo->ownerId(), $chiffre, $todo->isDone(), $todo->createdAt(), $todo->updatedAt()));
    }

    public function delete(string $ownerId, string $id): void
    {
        $this->inner->delete($ownerId, $id);
    }

    public function deleteAllOf(string $ownerId): int
    {
        return $this->inner->deleteAllOf($ownerId);
    }

    public const LOT = 100;

    /**
     * Réécrit toutes les tâches de la personne sous sa clé ACTIVE : après un renouvellement, ou
     * pour protéger des valeurs claires héritées (`$seulementClaires`, rétrofit, ADR-002 point 4).
     * Une tâche illisible (clé détruite) est laissée telle quelle. Rend le nombre de réécrites.
     */
    public function reecrire(string $ownerId, bool $seulementClaires = false): int
    {
        $n = 0;
        for ($offset = 0; ($lot = $this->inner->findAll($ownerId, self::LOT, $offset)) !== []; $offset += self::LOT) {
            foreach ($lot as $brute) {
                if ($seulementClaires && Protecteur::protegee($brute->title())) {
                    continue;
                }
                $ouverte = $this->ouvrir($ownerId, $brute);
                if ($ouverte !== null) {
                    $this->save($ownerId, $ouverte);
                    $n++;
                }
            }
        }

        return $n;
    }

    public static function contexte(string $id): string
    {
        return 'todo:' . $id . ':title';
    }

    private function ouvrir(string $ownerId, Todo $todo): ?Todo
    {
        $titre = $this->protecteur->lire($ownerId, self::contexte($todo->id()), $todo->title());

        return $titre === null ? null : new Todo($todo->id(), $todo->ownerId(), $titre, $todo->isDone(), $todo->createdAt(), $todo->updatedAt());
    }
}
