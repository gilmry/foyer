<?php

declare(strict_types=1);

namespace TodoApp\Adapter;

use PDO;
use TodoApp\Adapter\Identity\OidcClient;
use TodoApp\Domain\Identity\IdentiteDeleguee;
use TodoApp\Adapter\Account\NativePasswordHasher;
use TodoApp\Adapter\Account\PdoAccessTokenRepository;
use TodoApp\Adapter\Account\PdoSessionRepository;
use TodoApp\Adapter\Account\PdoAccountRepository;
use TodoApp\Adapter\Account\PdoAttemptLimiter;
use TodoApp\Adapter\Account\PdoSecondFactorStore;
use TodoApp\Adapter\Account\RandomTokenGenerator;
use TodoApp\Adapter\Account\SodiumSecretBox;
use TodoApp\Adapter\Account\SystemRandomBytes;
use TodoApp\Adapter\Protection\PdoCoffreDeCles;
use TodoApp\Adapter\Protection\ProtectionFactory;
use TodoApp\Adapter\Todo\RealClock;
use TodoApp\Adapter\Todo\RepositoryFactory;
use TodoApp\Adapter\Todo\UuidGenerator;
use TodoApp\Application\Account\SecondFactorService;
use TodoApp\Application\Account\TokenFingerprint;
use TodoApp\Application\Protection\ProtectedTodoRepository;
use TodoApp\Application\Protection\Protecteur;
use TodoApp\Database;
use TodoApp\Domain\Account\AccessTokenRepository;
use TodoApp\Domain\Account\SessionRepository;
use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Account\PasswordHasher;
use TodoApp\Domain\Account\TokenGenerator;
use TodoApp\Domain\Protection\Chiffreur;
use TodoApp\Domain\Protection\CoffreDeCles;
use TodoApp\Domain\Todo\Clock;
use TodoApp\Domain\Todo\IdGenerator;

/**
 * Racine de composition des adaptateurs : la MÊME pour l'adaptateur vanilla, l'adaptateur
 * API Platform et les outils bin/. Connexion ouverte au premier besoin seulement.
 */
final class Services
{
    private ?PDO $pdo = null;
    private ?ProtectedTodoRepository $todos = null;
    private ?PDO $clesPdo = null;
    private ?Protecteur $protecteur = null;

    /** @param array<string,mixed> $config */
    public function __construct(private readonly array $config)
    {
    }

    /** @return array<string,mixed> */
    public function config(): array
    {
        return $this->config;
    }

    public function pdo(): PDO
    {
        return $this->pdo ??= Database::connect($this->config);
    }

    public function todos(): ProtectedTodoRepository
    {
        // Le port est toujours décoré : en `clair`, une valeur déjà protégée rend 503 au lieu d'être
        // servie chiffrée (ADR-002 du kit, point 4).
        return $this->todos ??= new ProtectedTodoRepository(RepositoryFactory::make($this->config, $this->pdo()), $this->protecteur());
    }

    /** Protection par personne (ADR-002) : chiffreur et coffre de clés montés en `par-personne` seulement. */
    public function protecteur(): Protecteur
    {
        if ($this->protecteur !== null) {
            return $this->protecteur;
        }
        if (!ProtectionFactory::parPersonne($this->config)) {
            return $this->protecteur = Protecteur::clair($this->ids(), $this->clock());
        }

        return $this->protecteur = new Protecteur(true, ProtectionFactory::chiffreur($this->config), $this->coffre(), $this->ids(), $this->clock());
    }

    public function chiffreur(): Chiffreur
    {
        return ProtectionFactory::chiffreur($this->config);
    }

    /** Coffre de clés, dans sa base séparée (`CLES_DB_*`). */
    public function coffre(): CoffreDeCles
    {
        if ((string) ($this->config['cles_db']['database'] ?? '') === '') {
            throw new \RuntimeException('Configuration : TODO_PROTECTION=par-personne exige le coffre de clés (CLES_DB_NAME).');
        }

        return new PdoCoffreDeCles($this->clesPdo ??= Database::connect(['db' => $this->config['cles_db']]));
    }

    public function accounts(): AccountRepository
    {
        // Toujours par le Protecteur (ADR-002, point 11) : aux anciens standards, le courriel est
        // son propre index, et un courriel protégé lu rend 503 au lieu d'être servi chiffré.
        return new PdoAccountRepository($this->pdo(), $this->protecteur());
    }

    public function tokens(): AccessTokenRepository
    {
        return new PdoAccessTokenRepository($this->pdo());
    }

    /** Sessions de l'adaptateur vanilla en identité déléguée (ADR-005) : empreintes seulement. */
    public function sessions(): SessionRepository
    {
        return new PdoSessionRepository($this->pdo());
    }

    /** Compteurs d'essais (connexion, inscription) : en base, sous verrou de la base. */
    public function attempts(): PdoAttemptLimiter
    {
        return new PdoAttemptLimiter($this->pdo());
    }

    public function hasher(): PasswordHasher
    {
        return new NativePasswordHasher();
    }

    public function tokenGenerator(): TokenGenerator
    {
        return new RandomTokenGenerator();
    }

    /** Empreinte des jetons, clé dérivée du secret de l'instance : sans secret, pas de jetons. */
    public function tokenFingerprint(): TokenFingerprint
    {
        return new TokenFingerprint((string) ($this->config['secret'] ?? ''));
    }

    public function clock(): Clock
    {
        return new RealClock();
    }

    public function ids(): IdGenerator
    {
        return new UuidGenerator();
    }

    /**
     * Second facteur (ADR-003). Exiger le facteur pour un rôle : un projet qui a des rôles passe ici
     * son crochet `requisPour` (par exemple : vrai pour un compte d'administration) et règle
     * l'instance à `facultatif`.
     */
    /**
     * Hors `suspendu`, la clé du second facteur est exigée (ADR-003, point 3) : sans elle, aucun des
     * deux adaptateurs ne sert l'API.
     *
     * @param array<string,mixed> $config
     */
    public static function exigerCleSecondFacteur(array $config): void
    {
        SodiumSecretBox::depuisConfig($config);
    }

    /** Authentification déléguée (TODO_IDENTITE=oidc, ADR-005) ; jamais construite en identité interne. */
    public function identiteDeleguee(): IdentiteDeleguee
    {
        $o = $this->config['oidc'];
        if (($this->config['identite'] ?? 'interne') !== 'oidc') {
            throw new \RuntimeException('Identité déléguée non configurée (TODO_IDENTITE=oidc).');
        }

        return new OidcClient($this->pdo(), (string) $o['issuer'], (string) $o['client_id'], (string) $o['client_secret'],
            (string) $o['redirect_uri'], (string) $o['issuer_interne']);
    }

    public function secondFactor(): SecondFactorService
    {
        return new SecondFactorService(
            new PdoSecondFactorStore($this->pdo()),
            $this->accounts(),
            SodiumSecretBox::depuisConfig($this->config),
            new SystemRandomBytes(),
            $this->attempts(),
            $this->tokenFingerprint(),
            $this->clock(),
            (string) ($this->config['second_factor'] ?? 'exige'),
        );
    }
}
