<?php

declare(strict_types=1);

namespace TodoApp\Application\Account;

use RuntimeException;

/**
 * Empreinte des jetons porteurs : HMAC-SHA-256 avec une clé de l'instance (ADR-001, amendé le
 * 2026-11-29, foyer#68). Si la base fuit seule, ses empreintes ne permettent ni de vérifier un
 * jeton candidat, ni de les rejouer contre une autre instance.
 *
 * La clé est DÉRIVÉE du secret de l'instance (clé « secret » de la configuration, KIT_SECRET) par
 * HKDF, avec un contexte propre aux jetons : un seul secret à poser, deux usages séparés. Changer
 * le secret révoque tous les jetons. Le jeton a 256 bits d'entropie : un hachage lent n'ajouterait rien.
 */
final class TokenFingerprint
{
    private const CONTEXT = 'kit-php/jetons-porteurs/v1';

    private readonly string $key;

    public function __construct(string $instanceSecret)
    {
        if (strlen($instanceSecret) < 32) {
            throw new RuntimeException('Configuration : le secret de l\'instance (clé « secret ») est absent ou trop court (32 caractères au moins).');
        }
        $this->key = hash_hkdf('sha256', $instanceSecret, 32, self::CONTEXT);
    }

    public function of(string $token): string
    {
        return hash_hmac('sha256', $token, $this->key);
    }
}
