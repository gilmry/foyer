<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/**
 * TOTP (RFC 6238) : HMAC-SHA-1, pas de 30 s, 6 chiffres, un pas de tolérance de part et d'autre
 * (ADR-003, point 2). Fonctions pures : l'heure et le dernier pas accepté viennent de l'appelant.
 */
final class Totp
{
    public const PAS = 30;
    public const CHIFFRES = 6;
    public const TOLERANCE = 1;
    public const OCTETS_SECRET = 20;
    private const BASE32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

    public static function pas(int $epoch): int
    {
        return intdiv($epoch, self::PAS);
    }

    public static function code(string $secret, int $pas): string
    {
        $h = hash_hmac('sha1', pack('J', $pas), $secret, true);
        $o = ord($h[19]) & 0x0f;
        $n = ((ord($h[$o]) & 0x7f) << 24) | (ord($h[$o + 1]) << 16) | (ord($h[$o + 2]) << 8) | ord($h[$o + 3]);

        return str_pad((string) ($n % (10 ** self::CHIFFRES)), self::CHIFFRES, '0', STR_PAD_LEFT);
    }

    /**
     * Rend le pas accepté, ou null. Chaque pas de la fenêtre est comparé en temps constant ; un pas
     * inférieur ou égal au dernier accepté est refusé (rejeu).
     */
    public static function verifier(string $secret, string $code, int $epoch, ?int $dernierPas): ?int
    {
        if (preg_match('/^\d{' . self::CHIFFRES . '}$/', $code) !== 1) {
            return null;
        }
        $courant = self::pas($epoch);
        $accepte = null;
        for ($d = -self::TOLERANCE; $d <= self::TOLERANCE; $d++) {
            $p = $courant + $d;
            $egal = hash_equals(self::code($secret, $p), $code);
            if ($egal && $accepte === null && ($dernierPas === null || $p > $dernierPas)) {
                $accepte = $p;
            }
        }

        return $accepte;
    }

    public static function base32(string $octets): string
    {
        $bits = '';
        foreach (str_split($octets) as $c) {
            $bits .= str_pad(decbin(ord($c)), 8, '0', STR_PAD_LEFT);
        }
        $sortie = '';
        foreach (str_split($bits, 5) as $bloc) {
            $sortie .= self::BASE32[bindec(str_pad($bloc, 5, '0'))];
        }

        return $sortie;
    }

    public static function uri(string $emetteur, string $compte, string $secretBase32): string
    {
        return sprintf(
            'otpauth://totp/%s:%s?secret=%s&issuer=%s&algorithm=SHA1&digits=%d&period=%d',
            rawurlencode($emetteur), rawurlencode($compte), $secretBase32, rawurlencode($emetteur), self::CHIFFRES, self::PAS,
        );
    }
}
