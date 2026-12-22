<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/**
 * Règles du second facteur et du verrouillage croissant (ADR-003 du kit, contrat commun foyer#46).
 */
final class SecondFactorRules
{
    public const EXIGE = 'exige';
    public const FACULTATIF = 'facultatif';
    public const SUSPENDU = 'suspendu';
    public const MODES = [self::EXIGE, self::FACULTATIF, self::SUSPENDU];

    public const COMPLETE = 'complete';
    public const MFA = 'mfa';
    public const ENROLEMENT = 'enrolement';

    /** Session partielle et enrôlement en attente : dix minutes. */
    public const PREAUTH_TTL = 600;
    public const ENROLEMENT_TTL = 600;
    /** Un jeton porteur naît d'une session ouverte il y a moins de cinq minutes. */
    public const SESSION_RECENTE = 300;

    public const SEUIL_VERROU = 5;
    public const VERROU_BASE = 60;
    public const VERROU_MAX = 3600;
    public const MEMOIRE_ECHECS = 86400;

    public const CODES_RECUPERATION = 10;
    public const LONGUEUR_CODE = 12;
    public const ALPHABET_CODE = 'abcdefghjkmnpqrstuvwxyz23456789';

    public static function mode(string $mode): string
    {
        if (!in_array($mode, self::MODES, true)) {
            throw new \InvalidArgumentException(sprintf('Configuration : second facteur « %s » inconnu (exige, facultatif ou suspendu).', $mode));
        }

        return $mode;
    }

    /** L'étape qui suit un mot de passe juste (ADR-003, point 1). */
    public static function etape(string $mode, bool $enrole, bool $requisPourCompte): string
    {
        if ($mode === self::SUSPENDU) {
            return self::COMPLETE;
        }
        if ($enrole) {
            return self::MFA;
        }
        if ($mode === self::EXIGE || $requisPourCompte) {
            return self::ENROLEMENT;
        }

        return self::COMPLETE;
    }

    /** Attente après `$echecs` échecs mémorisés : 0 sous le seuil, puis 60 s doublées, plafond 1 h. */
    public static function dureeVerrou(int $echecs): int
    {
        if ($echecs < self::SEUIL_VERROU) {
            return 0;
        }

        return min(self::VERROU_MAX, self::VERROU_BASE * (2 ** min(10, $echecs - self::SEUIL_VERROU)));
    }

    public static function normaliserCode(string $code): string
    {
        return strtolower(str_replace(['-', ' '], '', trim($code)));
    }

    public static function formaterCode(string $code): string
    {
        return implode('-', str_split($code, 4));
    }
}
