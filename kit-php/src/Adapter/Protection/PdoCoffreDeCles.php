<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Protection;

use PDO;
use TodoApp\Domain\Protection\CleDePersonne;
use TodoApp\Domain\Protection\CleEnveloppee;
use TodoApp\Domain\Protection\CoffreDeCles;

/**
 * Coffre de clés en MySQL, dans une base SÉPARÉE de la base métier (`CLES_DB_*`, schéma
 * `database/cles/`). Tables `cles_personnes` (clés enveloppées) et `destructions` (journal sans
 * donnée personnelle).
 */
final class PdoCoffreDeCles implements CoffreDeCles
{
    public function __construct(private readonly PDO $db)
    {
    }

    public function active(string $personne): ?CleDePersonne
    {
        return $this->une('SELECT cle_id, cle_enveloppee FROM cles_personnes WHERE personne_id = ? AND active = 1', [$personne]);
    }

    public function trouver(string $personne, string $cleId): ?CleDePersonne
    {
        return $this->une('SELECT cle_id, cle_enveloppee FROM cles_personnes WHERE personne_id = ? AND cle_id = ?', [$personne, $cleId]);
    }

    public function ajouter(string $personne, string $cleId, CleEnveloppee $enveloppee, \DateTimeImmutable $quand): void
    {
        $this->db->prepare('INSERT INTO cles_personnes (cle_id, personne_id, cle_enveloppee, active, cree_le) VALUES (?, ?, ?, 1, ?)')
            ->execute([$cleId, $personne, $enveloppee->valeur, $quand->format('Y-m-d H:i:s')]);
    }

    public function desactiver(string $personne): void
    {
        $this->db->prepare('UPDATE cles_personnes SET active = 0 WHERE personne_id = ? AND active = 1')->execute([$personne]);
    }

    public function detruireTout(string $personne, string $motif, \DateTimeImmutable $quand, int $retentionS): int
    {
        return $this->detruireSauf($personne, '', $motif, $quand, $retentionS);
    }

    public function detruireSauf(string $personne, string $garder, string $motif, \DateTimeImmutable $quand, int $retentionS): int
    {
        $this->db->beginTransaction();
        try {
            $s = $this->db->prepare('SELECT cle_id FROM cles_personnes WHERE personne_id = ? AND cle_id <> ? FOR UPDATE');
            $s->execute([$personne, $garder]);
            $ids = $s->fetchAll(PDO::FETCH_COLUMN);
            $journal = $this->db->prepare('INSERT IGNORE INTO destructions (cle_id, detruite_le, fin_retention, motif) VALUES (?, ?, ?, ?)');
            foreach ($ids as $id) {
                $journal->execute([$id, $quand->format('Y-m-d H:i:s'), $quand->modify('+' . max(0, $retentionS) . ' seconds')->format('Y-m-d H:i:s'), $motif]);
            }
            $this->db->prepare('DELETE FROM cles_personnes WHERE personne_id = ? AND cle_id <> ?')->execute([$personne, $garder]);
            $this->db->commit();
        } catch (\Throwable $e) {
            $this->db->rollBack();
            throw $e;
        }

        return count($ids);
    }

    public function rejouerJournal(): int
    {
        $s = $this->db->prepare('DELETE FROM cles_personnes WHERE cle_id IN (SELECT cle_id FROM destructions)');
        $s->execute();

        return $s->rowCount();
    }

    public function lot(?string $apres, int $taille): array
    {
        $s = $this->db->prepare('SELECT personne_id, cle_id, cle_enveloppee FROM cles_personnes WHERE cle_id > ? ORDER BY cle_id LIMIT ?');
        $s->bindValue(1, $apres ?? '');
        $s->bindValue(2, max(1, $taille), PDO::PARAM_INT);
        $s->execute();

        return array_map(
            static fn (array $r): array => [(string) $r['personne_id'], new CleDePersonne((string) $r['cle_id'], new CleEnveloppee((string) $r['cle_enveloppee']))],
            $s->fetchAll(PDO::FETCH_ASSOC),
        );
    }

    public function remplacerEnveloppe(string $personne, string $cleId, CleEnveloppee $ancienne, CleEnveloppee $nouvelle): bool
    {
        $s = $this->db->prepare('UPDATE cles_personnes SET cle_enveloppee = ? WHERE personne_id = ? AND cle_id = ? AND cle_enveloppee = ?');
        $s->execute([$nouvelle->valeur, $personne, $cleId, $ancienne->valeur]);

        return $s->rowCount() === 1;
    }

    /** @param list<string> $params */
    private function une(string $sql, array $params): ?CleDePersonne
    {
        $s = $this->db->prepare($sql);
        $s->execute($params);
        $r = $s->fetch(PDO::FETCH_ASSOC);

        return $r === false ? null : new CleDePersonne((string) $r['cle_id'], new CleEnveloppee((string) $r['cle_enveloppee']));
    }
}
