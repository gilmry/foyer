<?php

declare(strict_types=1);

namespace TodoApp\Domain\Protection;

/**
 * Port du coffre de clés (ADR-002, point 2) : les clés de personne ENVELOPPÉES, dans une base
 * SÉPARÉE de la base métier, et le journal des destructions. Une sauvegarde de la base métier
 * n'emporte aucune clé ; restaurer le coffre ne ressuscite pas une clé détruite, une fois le
 * journal rejoué.
 */
interface CoffreDeCles
{
    public const MOTIF_EFFACEMENT = 'effacement';
    public const MOTIF_COMPROMISSION = 'compromission';

    /** La clé active de la personne, s'il y en a une. */
    public function active(string $personne): ?CleDePersonne;

    /** Une clé de la personne, active ou non ; `null` si elle n'existe pas (ou plus). */
    public function trouver(string $personne, string $cleId): ?CleDePersonne;

    /** Ajoute une clé, qui devient l'active de la personne. */
    public function ajouter(string $personne, string $cleId, CleEnveloppee $enveloppee, \DateTimeImmutable $quand): void;

    /**
     * Détruit toutes les clés de la personne et journalise chaque destruction (identifiant de clé,
     * motif, date, échéance de purge) SANS donnée personnelle. Rend le nombre de clés détruites.
     */
    public function detruireTout(string $personne, string $motif, \DateTimeImmutable $quand, int $retentionS): int;

    /**
     * Renouvellement (ADR-002, point 6.3) : la clé active de la personne cesse de l'être ; elle
     * reste lisible jusqu'à sa destruction. La clé suivante s'ajoute par `ajouter`.
     */
    public function desactiver(string $personne): void;

    /**
     * Détruit les clés de la personne SAUF `$garder` (la nouvelle), journalisées comme par
     * `detruireTout`. Rend le nombre de clés détruites.
     */
    public function detruireSauf(string $personne, string $garder, string $motif, \DateTimeImmutable $quand, int $retentionS): int;

    /** Après la restauration d'une sauvegarde du coffre : redétruit les clés du journal. */
    public function rejouerJournal(): int;

    /**
     * Lot de clés, par identifiant croissant, après `$apres`.
     *
     * @return list<array{0:string,1:CleDePersonne}> (personne, clé)
     */
    public function lot(?string $apres, int $taille): array;

    /**
     * Remplace l'enveloppe d'une clé SI elle est toujours `$ancienne` (une clé détruite ou
     * renouvelée entre-temps n'est pas ressuscitée). Rend vrai si la ligne a changé.
     */
    public function remplacerEnveloppe(string $personne, string $cleId, CleEnveloppee $ancienne, CleEnveloppee $nouvelle): bool;
}
