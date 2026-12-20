<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Protection;

use TodoApp\Domain\Protection\Chiffreur;

/**
 * Choix du chiffreur par l'environnement (ADR-002 du kit) :
 * - `TODO_PROTECTION` : `clair` (défaut, anciens standards) ou `par-personne` ;
 * - `CHIFFREMENT` : `local` (développement : refusé dès que `KIT_PUBLIC_URL` est posée) ou
 *   `openbao` (`OPENBAO_ADDR`, `OPENBAO_CLE` (défaut `kit-php`), et `OPENBAO_ROLE_ID` +
 *   `OPENBAO_SECRET_ID`, ou `OPENBAO_JETON` du mode dev ; les deux accès sont exclusifs) ;
 * - coffre de clés : `CLES_DB_HOST`, `CLES_DB_PORT`, `CLES_DB_NAME`, `CLES_DB_USER`,
 *   `CLES_DB_PASSWORD`, obligatoires en `par-personne`.
 * Une configuration incohérente est refusée avec sa cause, jamais avec la valeur d'un secret.
 */
final class ProtectionFactory
{
    /** @param array<string,mixed> $config */
    public static function parPersonne(array $config): bool
    {
        return match ($config['protection']['mode'] ?? 'clair') {
            'clair' => false,
            'par-personne' => true,
            default => throw new \RuntimeException('Configuration : TODO_PROTECTION doit valoir clair ou par-personne.'),
        };
    }

    /** @param array<string,mixed> $config */
    public static function chiffreur(array $config): Chiffreur
    {
        $p = $config['protection'] ?? [];
        $variante = (string) ($p['chiffrement'] ?? '');
        if ($variante === 'local') {
            if ((string) ($config['public_url'] ?? '') !== '') {
                throw new \RuntimeException('Configuration : CHIFFREMENT=local est réservé au développement (KIT_PUBLIC_URL posée).');
            }
            if (strlen((string) ($config['secret'] ?? '')) < 32) {
                throw new \RuntimeException('Configuration : CHIFFREMENT=local exige le secret de l\'instance.');
            }

            return new ChiffreurLocal((string) $config['secret']);
        }
        if ($variante !== 'openbao') {
            throw new \RuntimeException('Configuration : TODO_PROTECTION=par-personne exige CHIFFREMENT=openbao (ou local en développement).');
        }
        $adresse = rtrim((string) ($p['openbao_addr'] ?? ''), '/');
        if ($adresse === '') {
            throw new \RuntimeException('Configuration : OPENBAO_ADDR manquant.');
        }
        $role = self::nonVide($p['openbao_role_id'] ?? null);
        $secretId = self::nonVide($p['openbao_secret_id'] ?? null);
        $jeton = self::nonVide($p['openbao_jeton'] ?? null);
        if ($role !== null && $jeton !== null) {
            throw new \RuntimeException('Configuration : OPENBAO_ROLE_ID et OPENBAO_JETON sont exclusifs.');
        }
        if ($role !== null && $secretId === null) {
            throw new \RuntimeException('Configuration : OPENBAO_SECRET_ID manquant (AppRole).');
        }
        if ($role === null && $jeton === null) {
            throw new \RuntimeException('Configuration : OPENBAO_ROLE_ID + OPENBAO_SECRET_ID, ou OPENBAO_JETON, manquant.');
        }

        return new ChiffreurOpenBao($adresse, (string) ($p['openbao_cle'] ?? 'kit-php'), $jeton, $role, $secretId);
    }

    private static function nonVide(mixed $v): ?string
    {
        return is_string($v) && trim($v) !== '' ? $v : null;
    }
}
