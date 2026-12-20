<?php

declare(strict_types=1);

namespace TodoApp\Application\Protection;

use TodoApp\Domain\Protection\Chiffreur;
use TodoApp\Domain\Protection\CoffreDeCles;

/**
 * Après une rotation de la clé maîtresse (ADR-002, point 6.2) : chaque clé de personne est
 * réenveloppée sous la version courante, PAR LE SERVICE DE CLÉS (`rewrap` : elle n'existe jamais en
 * clair hors du coffre). Par lots, rejouable ; une clé détruite ou renouvelée pendant le passage
 * n'est pas ressuscitée. Le bilan donne la plus ancienne version encore en usage : la valeur que
 * l'opérateur pose ensuite en version minimale (`coffre-serveur.sh relever-version`).
 */
final class ReenvelopperCles
{
    public function __construct(
        private readonly Chiffreur $chiffreur,
        private readonly CoffreDeCles $coffre,
        private readonly int $taille = 100,
    ) {
    }

    /** @return array{cles:int,reenveloppees:int,min:?int,max:?int} */
    public function execute(): array
    {
        $bilan = ['cles' => 0, 'reenveloppees' => 0, 'min' => null, 'max' => null];
        $apres = null;
        while (($lot = $this->coffre->lot($apres, max(1, $this->taille))) !== []) {
            foreach ($lot as [$personne, $cle]) {
                $apres = $cle->id;
                $bilan['cles']++;
                $retenue = $cle->enveloppee;
                $nouvelle = $this->chiffreur->reenvelopper($cle->enveloppee);
                if ($nouvelle !== null && $this->coffre->remplacerEnveloppe($personne, $cle->id, $cle->enveloppee, $nouvelle)) {
                    $bilan['reenveloppees']++;
                    $retenue = $nouvelle;
                }
                $v = $retenue->versionMaitresse();
                if ($v !== null) {
                    $bilan['min'] = $bilan['min'] === null ? $v : min($bilan['min'], $v);
                    $bilan['max'] = $bilan['max'] === null ? $v : max($bilan['max'], $v);
                }
            }
        }

        return $bilan;
    }
}
