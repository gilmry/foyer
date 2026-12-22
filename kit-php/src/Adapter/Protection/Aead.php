<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Protection;

use TodoApp\Domain\Protection\ChiffrementIntegriteException;

/**
 * XChaCha20-Poly1305 (IETF) de libsodium : nonce aléatoire de 24 octets, étiquette de 16, les
 * données associées liant le chiffré à son emplacement. Écart motivé avec l'AES-256-GCM de
 * kit-actix (ADR-002 du kit, point 1) : même propriété (AEAD), sans dépendre de l'AES matériel ni
 * d'un nonce de 12 octets dont le tirage aléatoire limite le volume par clé.
 */
final class Aead
{
    public static function chiffrer(string $cle, string $contexte, string $clair): string
    {
        $nonce = random_bytes(SODIUM_CRYPTO_AEAD_XCHACHA20POLY1305_IETF_NPUBBYTES);

        return $nonce . sodium_crypto_aead_xchacha20poly1305_ietf_encrypt($clair, $contexte, $nonce, $cle);
    }

    public static function dechiffrer(string $cle, string $contexte, string $chiffre): string
    {
        $n = SODIUM_CRYPTO_AEAD_XCHACHA20POLY1305_IETF_NPUBBYTES;
        if (strlen($chiffre) < $n + SODIUM_CRYPTO_AEAD_XCHACHA20POLY1305_IETF_ABYTES) {
            throw new ChiffrementIntegriteException('chiffré tronqué');
        }
        $clair = sodium_crypto_aead_xchacha20poly1305_ietf_decrypt(substr($chiffre, $n), $contexte, substr($chiffre, 0, $n), $cle);
        if ($clair === false) {
            throw new ChiffrementIntegriteException('chiffré altéré, ou contexte ou clé différents');
        }

        return $clair;
    }
}
