<?php

declare(strict_types=1);

namespace TodoApp\Domain\Protection;

/**
 * Port de chiffrement par enveloppe (ADR-002). Chaque personne a sa clé de données ; elle chiffre
 * ses champs, puis n'est conservée qu'enveloppée par une clé maîtresse que l'application ne voit pas
 * forcément (dans le transit d'OpenBao). Adaptateurs : `local` (développement seulement) et
 * `openbao`, dans src/Adapter/Protection/.
 *
 * `contexte` lie un chiffré à son emplacement (objet et champ) : un champ copié d'un objet vers un
 * autre, ou d'un champ vers un autre, ne se déchiffre plus.
 */
interface Chiffreur
{
    /** `local` ou `openbao`. */
    public function variante(): string;

    /**
     * Engendre une clé de données, rendue en clair et enveloppée.
     *
     * @return array{0:CleDonnees,1:CleEnveloppee}
     * @throws ChiffrementIndisponibleException
     */
    public function nouvelleCle(): array;

    /** @throws ChiffrementIndisponibleException|ChiffrementIntegriteException */
    public function desenvelopper(CleEnveloppee $cle): CleDonnees;

    /** Rend des octets (nonce ‖ chiffré ‖ étiquette). */
    public function chiffrerChamp(CleDonnees $cle, string $contexte, string $clair): string;

    /** @throws ChiffrementIntegriteException */
    public function dechiffrerChamp(CleDonnees $cle, string $contexte, string $chiffre): string;

    /**
     * Réenveloppe sous la version COURANTE de la clé maîtresse, sans jamais livrer la clé en clair
     * (`transit/rewrap`). `null` : déjà sous la version courante, ou variante sans versions.
     *
     * @throws ChiffrementIndisponibleException
     */
    public function reenvelopper(CleEnveloppee $cle): ?CleEnveloppee;
}
