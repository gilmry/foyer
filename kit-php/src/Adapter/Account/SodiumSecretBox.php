<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Account;

use RuntimeException;
use TodoApp\Adapter\Protection\Aead;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Domain\Account\SecretBox;

/**
 * Secret du second facteur chiffré au repos (ADR-003, point 3) : XChaCha20-Poly1305, l'identifiant
 * du compte en donnée associée, sous la clé d'instance du second facteur (`TODO_MFA_KEY`, clé
 * « mfa_key », 64 caractères hexadécimaux), comme kit-actix (ADR-009). C'est un secret
 * d'authentification de l'instance, pas une donnée de la personne : il n'est pas chiffré par le
 * Chiffreur de la personne, et il disparaît avec le compte (ON DELETE CASCADE, migration 0005).
 *
 * Chaque chiffré porte l'identifiant de sa clé (8 octets de son SHA-256). `TODO_MFA_KEY_ANCIENNES`
 * (séparées par des virgules) garde les anciennes lisibles : la rotation chiffre les nouveaux
 * enrôlements sous la nouvelle clé. Perdre la clé ferme tous les seconds facteurs.
 */
final class SodiumSecretBox implements SecretBox
{
    private const PREFIXE = 'sf2:';
    private const ID = 8;

    /** @var array<string,string> identifiant de clé => clé ; la première chiffre */
    private array $cles = [];

    public function __construct(string $cle, string $anciennes = '')
    {
        if (trim($cle) === '') {
            return;
        }
        foreach (array_merge([$cle], explode(',', $anciennes)) as $hex) {
            $hex = trim($hex);
            if ($hex === '') {
                continue;
            }
            if (preg_match('/\A[0-9a-fA-F]{64}\z/', $hex) !== 1) {
                throw new RuntimeException('Configuration : une clé du second facteur (TODO_MFA_KEY, TODO_MFA_KEY_ANCIENNES) doit compter 64 caractères hexadécimaux.');
            }
            $octets = (string) hex2bin($hex);
            $this->cles[substr(hash('sha256', $octets, true), 0, self::ID)] ??= $octets;
        }
    }

    /**
     * La boîte de l'instance. Hors `suspendu`, la clé est exigée : sans elle, l'API ne sert rien
     * (le pendant du refus de démarrer de kit-actix).
     *
     * @param array<string,mixed> $config
     */
    public static function depuisConfig(array $config): self
    {
        $box = new self((string) ($config['mfa_key'] ?? ''), (string) ($config['mfa_key_anciennes'] ?? ''));
        // Identité déléguée (ADR-005) : le second facteur est celui du fournisseur, la clé n'est pas exigée.
        if (!$box->disponible() && ($config['second_factor'] ?? SecondFactorRules::EXIGE) !== SecondFactorRules::SUSPENDU
            && ($config['identite'] ?? 'interne') !== 'oidc') {
            throw new RuntimeException('Configuration : la clé du second facteur (TODO_MFA_KEY, clé « mfa_key ») est absente.');
        }

        return $box;
    }

    public function __destruct()
    {
        foreach ($this->cles as &$cle) {
            sodium_memzero($cle);
        }
    }

    public function disponible(): bool
    {
        return $this->cles !== [];
    }

    public function seal(string $clair, string $accountId): string
    {
        $id = array_key_first($this->cles);
        if ($id === null) {
            throw new RuntimeException('Second facteur : aucune clé.');
        }

        return self::PREFIXE . base64_encode($id . Aead::chiffrer($this->cles[$id], 'second-facteur:' . $accountId, $clair));
    }

    public function open(string $chiffre, string $accountId): string
    {
        $octets = str_starts_with($chiffre, self::PREFIXE) ? base64_decode(substr($chiffre, strlen(self::PREFIXE)), true) : false;
        if ($octets === false) {
            throw new RuntimeException('Second facteur : format inconnu.');
        }
        $cle = $this->cles[substr($octets, 0, self::ID)] ?? null;
        if ($cle === null) {
            throw new RuntimeException('Second facteur : clé inconnue (perdue ou retirée des anciennes).');
        }

        return Aead::dechiffrer($cle, 'second-facteur:' . $accountId, substr($octets, self::ID));
    }
}
