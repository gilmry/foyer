<?php

declare(strict_types=1);

namespace TodoApp\Application\Protection;

use TodoApp\Domain\Protection\ChiffrementIndisponibleException;
use TodoApp\Domain\Protection\ChiffrementIntegriteException;
use TodoApp\Domain\Protection\Chiffreur;
use TodoApp\Domain\Protection\CleDonnees;
use TodoApp\Domain\Protection\CoffreDeCles;
use TodoApp\Domain\Todo\Clock;
use TodoApp\Domain\Todo\IdGenerator;

/**
 * Protection par personne (ADR-002) : chaque valeur protégée est chiffrée sous la clé de SA
 * personne, et s'écrit `pp1:<identifiant de clé>:<base64>`.
 *
 * - `par-personne` (`$actif`) : on écrit chiffré ; une valeur sans en-tête est une valeur claire
 *   héritée (rétrofit, ADR-002 point 4), lue telle quelle et protégée à sa prochaine écriture ; une
 *   valeur dont la clé n'existe plus (effacée) est ILLISIBLE : `lire` rend `null`.
 * - `clair` : on écrit en clair ; une valeur `pp1:` lue est INDISPONIBLE (503), jamais prise pour
 *   effacée, jamais servie chiffrée.
 *
 * Les clés ouvertes ne vivent que le temps de l'objet, c'est-à-dire d'une requête : PHP ne garde
 * rien d'une requête à l'autre (pas de cache des clés, écart motivé avec kit-actix, ADR-002 du kit).
 */
final class Protecteur
{
    public const ENTETE = 'pp1:';

    /** @var array<string,CleDonnees> clés ouvertes pendant la requête, par identifiant */
    private array $ouvertes = [];

    public function __construct(
        private readonly bool $actif,
        private readonly ?Chiffreur $chiffreur,
        private readonly ?CoffreDeCles $coffre,
        private readonly IdGenerator $ids,
        private readonly Clock $clock,
    ) {
        if ($actif && ($chiffreur === null || $coffre === null)) {
            throw new \LogicException('La protection par personne exige un chiffreur et un coffre de clés.');
        }
    }

    /** Anciens standards : rien n'est chiffré, une valeur protégée lue est indisponible (503). */
    public static function clair(IdGenerator $ids, Clock $clock): self
    {
        return new self(false, null, null, $ids, $clock);
    }

    public function actif(): bool
    {
        return $this->actif;
    }

    public function proteger(string $personne, string $contexte, string $clair): string
    {
        if (!$this->actif) {
            return $clair;
        }
        [$cleId, $cle] = $this->cleActive($personne);

        return self::ENTETE . $cleId . ':' . base64_encode($this->chiffreur->chiffrerChamp($cle, $contexte, $clair));
    }

    /**
     * Index de recherche d'une valeur protégée (le courriel d'un compte) : aux nouveaux standards,
     * son index aveugle, calculé par le service de clés ; jamais de repli sur le clair (une panne
     * lève ChiffrementIndisponibleException, 503). Aux anciens standards, la valeur elle-même.
     */
    public function indexer(string $contexte, string $valeur): string
    {
        return $this->actif ? $this->chiffreur->indexer($contexte, $valeur) : $valeur;
    }

    /** La valeur en clair ; `null` si sa clé n'existe plus (personne effacée, clé détruite). */
    public function lire(string $personne, string $contexte, string $valeur): ?string
    {
        if (!str_starts_with($valeur, self::ENTETE)) {
            return $valeur;
        }
        if (!$this->actif) {
            throw new ChiffrementIndisponibleException('valeur protégée lue aux anciens standards');
        }
        $parties = explode(':', $valeur, 3);
        $chiffre = base64_decode($parties[2] ?? '', true);
        if ($chiffre === false || ($parties[1] ?? '') === '') {
            throw new ChiffrementIntegriteException('valeur protégée mal formée');
        }
        $cle = $this->ouvrir($personne, $parties[1]);

        return $cle === null ? null : $this->chiffreur->dechiffrerChamp($cle, $contexte, $chiffre);
    }

    /** Détruit les clés de la personne (journalisées, sans donnée personnelle). */
    public function detruireTout(string $personne, string $motif, int $retentionS): int
    {
        $this->ouvertes = [];
        if ($this->coffre === null) {
            return 0;
        }

        return $this->coffre->detruireTout($personne, $motif, $this->clock->now(), $retentionS);
    }

    /**
     * Renouvellement de la clé de la personne (ADR-002, point 6.3), premier temps : l'ancienne
     * cesse d'être active (elle reste lisible), une nouvelle est tirée. Rend son identifiant.
     */
    public function renouveler(string $personne): string
    {
        if (!$this->actif) {
            throw new \LogicException('Renouveler une clé exige la protection par personne.');
        }
        $this->coffre->desactiver($personne);

        return $this->cleActive($personne)[0];
    }

    /** Second temps, une fois tout réécrit sous la nouvelle : les autres clés sont détruites. */
    public function detruireAnciennes(string $personne, string $garder, string $motif, int $retentionS): int
    {
        $this->ouvertes = array_intersect_key($this->ouvertes, [$garder => true]);

        return $this->coffre->detruireSauf($personne, $garder, $motif, $this->clock->now(), $retentionS);
    }

    /** Vrai si la valeur est déjà protégée (`pp1:`), quel que soit le mode. */
    public static function protegee(string $valeur): bool
    {
        return str_starts_with($valeur, self::ENTETE);
    }

    /** @return array{0:string,1:CleDonnees} */
    private function cleActive(string $personne): array
    {
        $active = $this->coffre->active($personne);
        if ($active !== null) {
            return [$active->id, $this->ouvrir($personne, $active->id) ?? throw new ChiffrementIntegriteException('clé active introuvable')];
        }
        [$cle, $enveloppee] = $this->chiffreur->nouvelleCle();
        $cleId = $this->ids->uuid();
        $this->coffre->ajouter($personne, $cleId, $enveloppee, $this->clock->now());
        $this->ouvertes[$cleId] = $cle;

        return [$cleId, $cle];
    }

    private function ouvrir(string $personne, string $cleId): ?CleDonnees
    {
        if (isset($this->ouvertes[$cleId])) {
            return $this->ouvertes[$cleId];
        }
        $trouvee = $this->coffre->trouver($personne, $cleId);
        if ($trouvee === null) {
            return null;
        }

        return $this->ouvertes[$cleId] = $this->chiffreur->desenvelopper($trouvee->enveloppee);
    }
}
