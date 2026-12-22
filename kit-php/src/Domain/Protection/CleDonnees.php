<?php

declare(strict_types=1);

namespace TodoApp\Domain\Protection;

/**
 * Clé de données en clair (32 octets). Jamais persistée, jamais affichée : `var_dump`, `print_r`
 * et les journaux ne voient que « *** » ; ses octets sont effacés de la mémoire à sa libération.
 */
final class CleDonnees
{
    /** `null` une fois effacée de la mémoire (sodium_memzero). */
    private ?string $octets;

    public function __construct(string $octets)
    {
        if (strlen($octets) !== 32) {
            throw new ChiffrementIntegriteException('clé de données de taille inattendue');
        }
        $this->octets = $octets;
    }

    public function octets(): string
    {
        return $this->octets ?? throw new \LogicException('clé de données déjà effacée');
    }

    /** @return array{cle:string} */
    public function __debugInfo(): array
    {
        return ['cle' => '***'];
    }

    public function __serialize(): array
    {
        throw new \LogicException('Une clé de données ne se sérialise pas.');
    }

    public function __destruct()
    {
        if ($this->octets !== null) {
            sodium_memzero($this->octets);
        }
    }
}
