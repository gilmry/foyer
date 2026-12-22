<?php

declare(strict_types=1);

namespace TodoApp\Domain\Identity;

use TodoApp\Domain\Account\AccountRules;

/**
 * Identité transmise par un fournisseur OpenID Connect (ADR-005 du kit), une fois son jeton
 * d'identité vérifié. Un compte délégué est désigné par (émetteur, sujet) et JAMAIS par son
 * courriel : un compte interne au même courriel n'est pas rattaché (prise de compte).
 */
final class ExternalIdentity
{
    public const BORNE = 255;

    private function __construct(public readonly string $issuer, public readonly string $subject, public readonly string $email)
    {
    }

    /** @throws IdentiteDelegueeRefuseeException */
    public static function of(string $issuer, string $subject, mixed $email): self
    {
        if ($issuer === '' || strlen($issuer) > self::BORNE || $subject === '' || strlen($subject) > self::BORNE) {
            throw new IdentiteDelegueeRefuseeException('émetteur ou sujet absent ou trop long');
        }
        $email = is_string($email) ? AccountRules::normalizeEmail($email) : '';
        if ($email === '' || mb_strlen($email) > AccountRules::EMAIL_MAX || !preg_match('/^[^@\s]+@[^@\s]+\.[^@\s]+$/', $email)) {
            throw new IdentiteDelegueeRefuseeException('courriel absent ou invalide');
        }

        return new self($issuer, $subject, $email);
    }
}
