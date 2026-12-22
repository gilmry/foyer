<?php

declare(strict_types=1);

namespace TodoApp\Http\ApiPlatform\Security;

use Symfony\Component\Security\Core\Exception\UnsupportedUserException;
use Symfony\Component\Security\Core\Exception\UserNotFoundException;
use Symfony\Component\Security\Core\User\PasswordAuthenticatedUserInterface;
use Symfony\Component\Security\Core\User\PasswordUpgraderInterface;
use Symfony\Component\Security\Core\User\UserInterface;
use Symfony\Component\Security\Core\User\UserProviderInterface;
use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Account\AccountRules;

/**
 * Charge les comptes pour le composant de sécurité, par le port AccountRepository.
 *
 * @implements UserProviderInterface<SecurityUser>
 */
final class AccountUserProvider implements UserProviderInterface, PasswordUpgraderInterface
{
    public function __construct(private readonly AccountRepository $accounts)
    {
    }

    /**
     * Hachage Argon2id (réglages du kit) d'une valeur aléatoire jetée aussitôt : aucun mot de passe n'y
     * correspond. Il sert de LEURRE pour un courriel inconnu.
     */
    private const DECOY_HASH = '$argon2id$v=19$m=19456,t=2,p=1$QUY4MTZoZUFDdU1jMEprdA$L6HHdv6U1H3e4lPe7BeyL/VO8LZLrCPubnuywitH0gs';

    public function loadUserByIdentifier(string $identifier): UserInterface
    {
        $account = $this->accounts->findByEmail(AccountRules::normalizeEmail($identifier));
        if ($account === null) {
            // Compte inconnu : on rend un leurre plutôt que de lever UserNotFoundException. Le mot
            // de passe est alors vérifié (et refusé) contre un vrai hachage : même réponse ET même
            // temps de calcul que pour un mauvais mot de passe — le délai ne dit pas si le compte existe.
            return new SecurityUser('', AccountRules::normalizeEmail($identifier), self::DECOY_HASH);
        }

        return SecurityUser::fromAccount($account);
    }

    public function loadById(string $accountId): SecurityUser
    {
        $account = $this->accounts->findById($accountId);
        if ($account === null) {
            throw new UserNotFoundException();
        }

        return SecurityUser::fromAccount($account);
    }

    /** À chaque requête de session : le compte existe-t-il encore, le hachage est-il le même ? */
    public function refreshUser(UserInterface $user): UserInterface
    {
        if (!$user instanceof SecurityUser) {
            throw new UnsupportedUserException();
        }

        return $this->loadById($user->id);
    }

    /** Rehachage à la connexion (Argon2id à la place d'un ancien bcrypt, foyer#48). */
    public function upgradePassword(PasswordAuthenticatedUserInterface $user, #[\SensitiveParameter] string $newHashedPassword): void
    {
        if (!$user instanceof SecurityUser || $user->id === '') {
            return;
        }
        if ($this->accounts->changerHachage($user->id, $user->getPassword(), $newHashedPassword)) {
            $user->rehache($newHashedPassword);
        }
    }

    public function supportsClass(string $class): bool
    {
        return $class === SecurityUser::class;
    }
}
