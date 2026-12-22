<?php

declare(strict_types=1);

namespace TodoApp\Http;

/**
 * Protection CSRF d'une API JSON à cookie de session, commune aux deux adaptateurs : l'origine
 * d'une requête non sûre authentifiée par cookie est-elle admise ? Celle de l'adresse publique de
 * la configuration ; sans adresse configurée (harnais local), une origine du même hôte que la
 * requête. Origine absente : refusée.
 */
final class Origine
{
    public static function admise(string $origine, string $adressePublique, string $hote): bool
    {
        $origine = rtrim($origine, '/');
        if ($adressePublique !== '') {
            return self::origine($adressePublique) !== null && $origine === self::origine($adressePublique);
        }

        return $origine !== '' && parse_url($origine, PHP_URL_HOST) !== null
            && self::hotePort($origine) === strtolower($hote);
    }

    private static function origine(string $url): ?string
    {
        $p = parse_url($url);
        if (!isset($p['scheme'], $p['host'])) {
            return null;
        }

        return strtolower($p['scheme'] . '://' . $p['host']) . (isset($p['port']) ? ':' . $p['port'] : '');
    }

    private static function hotePort(string $url): string
    {
        $p = parse_url($url);

        return strtolower((string) ($p['host'] ?? '')) . (isset($p['port']) ? ':' . $p['port'] : '');
    }
}
