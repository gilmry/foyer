<?php

declare(strict_types=1);

namespace TodoApp\Tests\Fakes;

use TodoApp\Domain\Protection\CleDePersonne;
use TodoApp\Domain\Protection\CleEnveloppee;
use TodoApp\Domain\Protection\CoffreDeCles;

/** Coffre de clés en mémoire ; `$journal` est le journal des destructions, tel que le test le lit. */
final class FakeCoffreDeCles implements CoffreDeCles
{
    /** @var array<string,array{personne:string,cle:CleEnveloppee,active:bool}> */
    public array $cles = [];
    /** @var array<string,array{motif:string,quand:\DateTimeImmutable,fin:\DateTimeImmutable}> */
    public array $journal = [];

    public function active(string $personne): ?CleDePersonne
    {
        foreach ($this->cles as $id => $c) {
            if ($c['personne'] === $personne && $c['active']) {
                return new CleDePersonne($id, $c['cle']);
            }
        }

        return null;
    }

    public function trouver(string $personne, string $cleId): ?CleDePersonne
    {
        $c = $this->cles[$cleId] ?? null;

        return $c !== null && $c['personne'] === $personne ? new CleDePersonne($cleId, $c['cle']) : null;
    }

    public function ajouter(string $personne, string $cleId, CleEnveloppee $enveloppee, \DateTimeImmutable $quand): void
    {
        foreach ($this->cles as $id => $c) {
            if ($c['personne'] === $personne) {
                $this->cles[$id]['active'] = false;
            }
        }
        $this->cles[$cleId] = ['personne' => $personne, 'cle' => $enveloppee, 'active' => true];
    }

    public function desactiver(string $personne): void
    {
        foreach ($this->cles as $id => $c) {
            if ($c['personne'] === $personne) {
                $this->cles[$id]['active'] = false;
            }
        }
    }

    public function detruireTout(string $personne, string $motif, \DateTimeImmutable $quand, int $retentionS): int
    {
        return $this->detruireSauf($personne, '', $motif, $quand, $retentionS);
    }

    public function detruireSauf(string $personne, string $garder, string $motif, \DateTimeImmutable $quand, int $retentionS): int
    {
        $n = 0;
        foreach ($this->cles as $id => $c) {
            if ($c['personne'] === $personne && (string) $id !== $garder) {
                $this->journal[$id] = ['motif' => $motif, 'quand' => $quand, 'fin' => $quand->modify("+{$retentionS} seconds")];
                unset($this->cles[$id]);
                $n++;
            }
        }

        return $n;
    }

    public function rejouerJournal(): int
    {
        $n = 0;
        foreach (array_keys($this->journal) as $id) {
            if (isset($this->cles[$id])) {
                unset($this->cles[$id]);
                $n++;
            }
        }

        return $n;
    }

    public function lot(?string $apres, int $taille): array
    {
        $ids = array_keys($this->cles);
        sort($ids);
        $lot = [];
        foreach ($ids as $id) {
            if ($apres !== null && strcmp((string) $id, $apres) <= 0) {
                continue;
            }
            $lot[] = [$this->cles[$id]['personne'], new CleDePersonne((string) $id, $this->cles[$id]['cle'])];
            if (count($lot) === $taille) {
                break;
            }
        }

        return $lot;
    }

    public function remplacerEnveloppe(string $personne, string $cleId, CleEnveloppee $ancienne, CleEnveloppee $nouvelle): bool
    {
        $c = $this->cles[$cleId] ?? null;
        if ($c === null || $c['personne'] !== $personne || $c['cle']->valeur !== $ancienne->valeur) {
            return false;
        }
        $this->cles[$cleId]['cle'] = $nouvelle;

        return true;
    }
}
