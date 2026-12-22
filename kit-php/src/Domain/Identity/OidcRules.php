<?php

declare(strict_types=1);

namespace TodoApp\Domain\Identity;

/**
 * Règles pures de l'authentification déléguée, sans bibliothèque : PKCE, empreinte de l'état, et
 * revendications du jeton d'identité une fois sa SIGNATURE vérifiée par l'adaptateur.
 */
final class OidcRules
{
    /** Durée de vie d'une demande en cours, en secondes. */
    public const DUREE_DEMANDE = 600;
    /** Tolérance d'horloge sur l'échéance du jeton, en secondes. */
    public const TOLERANCE = 30;
    /** Signatures asymétriques seulement : ni `none`, ni HMAC (le secret du client deviendrait une clé de signature). */
    public const ALGORITHMES = ['RS256', 'RS384', 'RS512', 'ES256', 'ES384', 'PS256'];

    /** RFC 7636, S256 : base64url(SHA-256(vérificateur)), sans bourrage. */
    public static function defiPkce(string $verificateur): string
    {
        return rtrim(strtr(base64_encode(hash('sha256', $verificateur, true)), '+/', '-_'), '=');
    }

    /** L'état n'est gardé qu'en empreinte : une fuite de la table ne permet pas de forger un retour. */
    public static function empreinteEtat(string $etat): string
    {
        return hash('sha256', $etat);
    }

    public static function algorithmeAdmis(mixed $alg): bool
    {
        return is_string($alg) && in_array($alg, self::ALGORITHMES, true);
    }

    /**
     * Émetteur, audience, échéance, nonce, sujet ; courriel explicitement non vérifié refusé.
     *
     * @param array<string,mixed> $claims
     * @throws IdentiteDelegueeRefuseeException
     */
    public static function verifierRevendications(array $claims, string $issuer, string $clientId, string $nonce, int $maintenant): ExternalIdentity
    {
        if (($claims['iss'] ?? null) !== $issuer) {
            throw new IdentiteDelegueeRefuseeException('émetteur inattendu');
        }
        $aud = $claims['aud'] ?? null;
        $audiences = is_array($aud) ? $aud : [$aud];
        if (!in_array($clientId, $audiences, true)) {
            throw new IdentiteDelegueeRefuseeException('audience inattendue');
        }
        if (is_array($aud) && count($aud) > 1 && ($claims['azp'] ?? null) !== $clientId) {
            throw new IdentiteDelegueeRefuseeException('partie autorisée inattendue');
        }
        $exp = $claims['exp'] ?? null;
        if (!is_int($exp) || $exp + self::TOLERANCE < $maintenant) {
            throw new IdentiteDelegueeRefuseeException('jeton échu');
        }
        if (!is_string($claims['nonce'] ?? null) || !hash_equals($nonce, $claims['nonce'])) {
            throw new IdentiteDelegueeRefuseeException('nonce inattendu');
        }
        if (($claims['email_verified'] ?? null) === false) {
            throw new IdentiteDelegueeRefuseeException('courriel non vérifié par le fournisseur');
        }

        return ExternalIdentity::of($issuer, is_string($claims['sub'] ?? null) ? $claims['sub'] : '', $claims['email'] ?? null);
    }
}
