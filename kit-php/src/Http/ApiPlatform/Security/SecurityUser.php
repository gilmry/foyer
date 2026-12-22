<?php

declare(strict_types=1);

namespace TodoApp\Http\ApiPlatform\Security;

use Symfony\Component\Security\Core\User\EquatableInterface;
use Symfony\Component\Security\Core\User\PasswordAuthenticatedUserInterface;
use Symfony\Component\Security\Core\User\UserInterface;
use TodoApp\Domain\Account\Account;

/** Vue « sécurité Symfony » d'un compte. Vit dans l'adaptateur : le domaine ignore Symfony. */
final class SecurityUser implements UserInterface, PasswordAuthenticatedUserInterface, EquatableInterface
{
    public function __construct(
        public readonly string $id,
        public readonly string $email,
        private string $passwordHash,
        public readonly ?int $sessionsRevoqueesA = null,
    ) {
    }

    /**
     * Comparé à chaque requête au compte rechargé (refreshUser) : la session tombe si le compte a
     * changé de mot de passe ou si ses sessions ont été révoquées depuis son ouverture (opérateur,
     * reset-second-factor). Mêmes critères que la comparaison par défaut de Symfony, plus la révocation.
     */
    public function isEqualTo(UserInterface $user): bool
    {
        return $user instanceof self
            && $user->id === $this->id
            && $user->email === $this->email
            && hash_equals($this->passwordHash, $user->passwordHash)
            && $user->sessionsRevoqueesA === $this->sessionsRevoqueesA;
    }

    /** Rehachage à la connexion : l'objet du jeton porte le nouveau hachage (sinon refreshUser déconnecte). */
    public function rehache(string $hash): void
    {
        $this->passwordHash = $hash;
    }

    public static function fromAccount(Account $account): self
    {
        return new self($account->id(), $account->email(), $account->passwordHash(), $account->sessionsRevoqueesA());
    }

    public function getUserIdentifier(): string
    {
        return $this->email;
    }

    public function getRoles(): array
    {
        return ['ROLE_USER'];
    }

    public function getPassword(): string
    {
        return $this->passwordHash;
    }

    public function eraseCredentials(): void
    {
    }
}
