<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Protection;

use TodoApp\Domain\Protection\Chiffreur;
use TodoApp\Domain\Protection\CleDonnees;
use TodoApp\Domain\Protection\CleEnveloppee;

/**
 * Variante `local` : la clé maîtresse est dérivée du secret de l'instance, dans la mémoire de
 * l'application. DÉVELOPPEMENT SEULEMENT (refusée dès qu'une adresse publique est posée,
 * ProtectionFactory) : qui lit la configuration ouvre toutes les clés.
 */
final class ChiffreurLocal implements Chiffreur
{
    private const CONTEXTE_ENVELOPPE = 'kit-php:cle-de-personne';
    /** `null` une fois effacée de la mémoire (sodium_memzero). */
    private ?string $maitresse;

    public function __construct(string $secretInstance)
    {
        $this->maitresse = hash_hkdf('sha256', $secretInstance, 32, 'kit-php:protection:local');
    }

    public function variante(): string
    {
        return 'local';
    }

    public function nouvelleCle(): array
    {
        $octets = random_bytes(32);

        return [new CleDonnees($octets), new CleEnveloppee('local:' . base64_encode(Aead::chiffrer((string) $this->maitresse, self::CONTEXTE_ENVELOPPE, $octets)))];
    }

    public function desenvelopper(CleEnveloppee $cle): CleDonnees
    {
        $brut = str_starts_with($cle->valeur, 'local:') ? base64_decode(substr($cle->valeur, 6), true) : false;
        if ($brut === false) {
            throw new \TodoApp\Domain\Protection\ChiffrementIntegriteException('enveloppe locale mal formée');
        }

        return new CleDonnees(Aead::dechiffrer((string) $this->maitresse, self::CONTEXTE_ENVELOPPE, $brut));
    }

    public function chiffrerChamp(CleDonnees $cle, string $contexte, string $clair): string
    {
        return Aead::chiffrer($cle->octets(), $contexte, $clair);
    }

    public function dechiffrerChamp(CleDonnees $cle, string $contexte, string $chiffre): string
    {
        return Aead::dechiffrer($cle->octets(), $contexte, $chiffre);
    }

    public function indexer(string $contexte, string $valeur): string
    {
        // Clé d'index dérivée de la maîtresse, distincte d'elle (aucun HMAC sous la clé d'enveloppe).
        $cleIndex = hash_hmac('sha256', 'kit-php:cle-d-index', (string) $this->maitresse, true);

        return 'vault:v1:' . base64_encode(hash_hmac('sha256', $contexte . "\0" . $valeur, $cleIndex, true));
    }

    public function reenvelopper(CleEnveloppee $cle): ?CleEnveloppee
    {
        return null;
    }

    public function __destruct()
    {
        if ($this->maitresse !== null) {
            sodium_memzero($this->maitresse);
        }
    }
}
