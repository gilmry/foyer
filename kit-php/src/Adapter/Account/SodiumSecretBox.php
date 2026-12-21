<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Account;

use RuntimeException;
use TodoApp\Adapter\Protection\Aead;
use TodoApp\Domain\Account\SecretBox;

/**
 * Secret du second facteur chiffré au repos (ADR-003, point 3) : XChaCha20-Poly1305, l'identifiant
 * du compte en donnée associée. La clé est dérivée (HKDF) du secret de l'instance, sous un contexte
 * propre : jamais en base ni dans le dépôt. Changer le secret de l'instance ferme donc tous les
 * seconds facteurs (remise à zéro par l'opérateur), comme il révoque tous les jetons.
 */
final class SodiumSecretBox implements SecretBox
{
    private const PREFIXE = 'sf1:';
    private ?string $cle;

    public function __construct(string $instanceSecret)
    {
        if (strlen($instanceSecret) < 32) {
            throw new RuntimeException('Configuration : le secret de l\'instance est absent ou trop court.');
        }
        $this->cle = hash_hkdf('sha256', $instanceSecret, SODIUM_CRYPTO_AEAD_XCHACHA20POLY1305_IETF_KEYBYTES, 'kit-php/second-facteur/v1');
    }

    public function __destruct()
    {
        if ($this->cle !== null) {
            sodium_memzero($this->cle);
        }
    }

    public function seal(string $clair, string $accountId): string
    {
        return self::PREFIXE . base64_encode(Aead::chiffrer((string) $this->cle, 'second-facteur:' . $accountId, $clair));
    }

    public function open(string $chiffre, string $accountId): string
    {
        if (!str_starts_with($chiffre, self::PREFIXE)) {
            throw new RuntimeException('Second facteur : format inconnu.');
        }
        $octets = base64_decode(substr($chiffre, strlen(self::PREFIXE)), true);

        return Aead::dechiffrer((string) $this->cle, 'second-facteur:' . $accountId, $octets === false ? '' : $octets);
    }
}
