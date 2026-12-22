<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Account;

use DateTimeImmutable;
use PDO;
use PDOException;
use TodoApp\Domain\Account\Account;
use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Application\Protection\Protecteur;
use TodoApp\Domain\Account\EmailAlreadyUsedException;

/**
 * Comptes en SQL pur (PDO). Voir ADR-001 : pas de double implémentation pour les comptes.
 *
 * Courriel protégé (ADR-002, point 11, migration 0008) : avec un Protecteur actif
 * (TODO_PROTECTION=par-personne), `email` est chiffré sous la clé de SA personne et le compte se
 * retrouve par `email_index`, l'index aveugle calculé par le service de clés ; un compte dont la clé
 * est détruite N'EXISTE PLUS (introuvable par son courriel comme par son identifiant). Sans
 * Protecteur, ou aux anciens standards, l'index est le courriel lui-même.
 */
final class PdoAccountRepository implements AccountRepository
{
    public const CONTEXTE_INDEX = 'courriel';

    public function __construct(private readonly PDO $db, private readonly ?Protecteur $protecteur = null)
    {
    }

    /** Contexte du courriel chiffré : recopié sur un autre compte, il ne s'ouvre pas. */
    public static function contexteCourriel(string $id): string
    {
        return 'compte:' . $id . ':email';
    }

    public function findById(string $id): ?Account
    {
        return $this->one('SELECT * FROM accounts WHERE id = ? LIMIT 1', $id);
    }

    public function findByEmail(string $email): ?Account
    {
        $account = $this->one('SELECT * FROM accounts WHERE email_index = ? LIMIT 1', $this->index($email));

        // Ceinture et bretelles : même si la collation de la colonne redevenait insensible aux
        // accents ou à la casse, seul le courriel exactement égal désigne le compte.
        return $account !== null && $account->email() === $email ? $account : null;
    }

    public function add(Account $account): void
    {
        try {
            // La clé de la personne naît avec son courriel chiffré. Si l'index est déjà pris, cette
            // clé reste orpheline : elle ne chiffre rien et ne nomme personne.
            $index = $this->index($account->email());
            $email = $this->protecteur?->proteger($account->id(), self::contexteCourriel($account->id()), $account->email()) ?? $account->email();
            $this->db->prepare('INSERT INTO accounts (id, email, email_index, password_hash, created_at) VALUES (?, ?, ?, ?, ?)')
                ->execute([$account->id(), $email, $index, $account->passwordHash(), $account->createdAt()->format('Y-m-d H:i:s')]);
        } catch (PDOException $e) {
            if ($e->getCode() === '23000') {
                throw new EmailAlreadyUsedException();
            }
            throw $e;
        }
    }

    public function findByExternal(string $issuer, string $subject): ?Account
    {
        $s = $this->db->prepare('SELECT id FROM accounts WHERE external_issuer = ? AND external_subject = ? LIMIT 1');
        $s->execute([$issuer, $subject]);
        $id = $s->fetchColumn();

        return $id === false ? null : $this->findById((string) $id);
    }

    public function addDelegated(Account $account, string $issuer, string $subject): void
    {
        try {
            $email = $this->protecteur?->proteger($account->id(), self::contexteCourriel($account->id()), $account->email()) ?? $account->email();
            $this->db->prepare('INSERT INTO accounts (id, email, email_index, password_hash, created_at, external_issuer, external_subject) VALUES (?, ?, NULL, NULL, ?, ?, ?)')
                ->execute([$account->id(), $email, $account->createdAt()->format('Y-m-d H:i:s'), $issuer, $subject]);
        } catch (PDOException $e) {
            if ($e->getCode() === '23000') {
                throw new EmailAlreadyUsedException();
            }
            throw $e;
        }
    }

    public function changerHachage(string $id, string $ancien, string $nouveau): bool
    {
        $s = $this->db->prepare('UPDATE accounts SET password_hash = ? WHERE id = ? AND password_hash = ?');
        $s->execute([$nouveau, $id, $ancien]);

        return $s->rowCount() === 1;
    }

    public function revoquerSessions(string $id, int $instant): void
    {
        $this->db->prepare('UPDATE accounts SET sessions_revoquees_a = ? WHERE id = ?')->execute([$instant, $id]);
    }

    public function delete(string $id): bool
    {
        // Les jetons partent avec le compte (clé étrangère ON DELETE CASCADE).
        $s = $this->db->prepare('DELETE FROM accounts WHERE id = ?');
        $s->execute([$id]);

        return $s->rowCount() > 0;
    }

    public function reecrireCourriel(string $id, bool $seulementClair = false): bool
    {
        if ($this->protecteur === null || !$this->protecteur->actif()) {
            return false;
        }
        $s = $this->db->prepare('SELECT email, email_index, external_subject FROM accounts WHERE id = ?');
        $s->execute([$id]);
        $row = $s->fetch();
        if (!$row) {
            return false;
        }
        $stocke = (string) $row['email'];
        // Un compte délégué n'a pas d'index (ADR-005) : il n'en reçoit pas.
        $delegue = $row['external_subject'] !== null;
        if ($seulementClair && Protecteur::protegee($stocke) && ($delegue || str_starts_with((string) $row['email_index'], 'vault:'))) {
            return false;
        }
        $clair = $this->protecteur->lire($id, self::contexteCourriel($id), $stocke);
        if ($clair === null) {
            return false;   // clé détruite : plus rien à réécrire
        }
        $this->db->prepare('UPDATE accounts SET email = ?, email_index = ? WHERE id = ?')
            ->execute([$this->protecteur->proteger($id, self::contexteCourriel($id), $clair), $delegue ? null : $this->index($clair), $id]);

        return true;
    }

    public function ids(?string $apres, int $taille): array
    {
        $s = $this->db->prepare('SELECT id FROM accounts WHERE id > ? ORDER BY id LIMIT ?');
        $s->bindValue(1, $apres ?? '');
        $s->bindValue(2, max(1, $taille), PDO::PARAM_INT);
        $s->execute();

        return array_map('strval', $s->fetchAll(PDO::FETCH_COLUMN));
    }

    private function one(string $sql, string $param): ?Account
    {
        $s = $this->db->prepare($sql);
        $s->execute([$param]);
        $row = $s->fetch();
        if (!$row) {
            return null;
        }
        $email = (string) $row['email'];
        if ($this->protecteur !== null) {
            $email = $this->protecteur->lire((string) $row['id'], self::contexteCourriel((string) $row['id']), $email);
            if ($email === null) {
                return null;   // clé détruite : le compte n'existe plus
            }
        }

        return new Account(
            (string) $row['id'],
            $email,
            (string) ($row['password_hash'] ?? ''),
            new DateTimeImmutable((string) $row['created_at']),
            isset($row['sessions_revoquees_a']) ? (int) $row['sessions_revoquees_a'] : null,
        );
    }

    private function index(string $email): string
    {
        return $this->protecteur?->indexer(self::CONTEXTE_INDEX, $email) ?? $email;
    }
}
