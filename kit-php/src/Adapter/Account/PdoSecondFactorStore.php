<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Account;

use PDO;
use TodoApp\Domain\Account\SecondFactor;
use TodoApp\Domain\Account\SecondFactorStore;

/** Second facteur en PDO (comptes en PDO seul, ADR-001) ; chaque consommation est un ordre conditionnel. */
final class PdoSecondFactorStore implements SecondFactorStore
{
    public function __construct(private readonly PDO $db)
    {
    }

    public function find(string $accountId): ?SecondFactor
    {
        $s = $this->db->prepare('SELECT secret_chiffre, actif, dernier_pas, en_attente_jusqua FROM second_factors WHERE account_id = ?');
        $s->execute([$accountId]);
        $r = $s->fetch(PDO::FETCH_ASSOC);
        if (!is_array($r)) {
            return null;
        }

        return new SecondFactor(
            $accountId,
            (string) $r['secret_chiffre'],
            (int) $r['actif'] === 1,
            $r['dernier_pas'] === null ? null : (int) $r['dernier_pas'],
            $r['en_attente_jusqua'] === null ? null : (int) $r['en_attente_jusqua'],
        );
    }

    public function startEnrolment(string $accountId, string $secretChiffre, int $jusqua): void
    {
        // Un facteur actif n'est jamais remplacé ici (seule la remise à zéro de l'opérateur le fait).
        $this->db->prepare(
            'INSERT INTO second_factors (account_id, secret_chiffre, actif, dernier_pas, en_attente_jusqua) VALUES (?, ?, 0, NULL, ?)
             ON DUPLICATE KEY UPDATE secret_chiffre = IF(actif = 1, secret_chiffre, VALUES(secret_chiffre)),
                                     en_attente_jusqua = IF(actif = 1, en_attente_jusqua, VALUES(en_attente_jusqua))'
        )->execute([$accountId, $secretChiffre, $jusqua]);
    }

    public function activate(string $accountId, int $pas, int $maintenant): bool
    {
        $s = $this->db->prepare('UPDATE second_factors SET actif = 1, dernier_pas = ?, en_attente_jusqua = NULL
            WHERE account_id = ? AND actif = 0 AND en_attente_jusqua >= ?');
        $s->execute([$pas, $accountId, $maintenant]);

        return $s->rowCount() === 1;
    }

    public function advance(string $accountId, int $pas): bool
    {
        $s = $this->db->prepare('UPDATE second_factors SET dernier_pas = ? WHERE account_id = ? AND actif = 1 AND (dernier_pas IS NULL OR dernier_pas < ?)');
        $s->execute([$pas, $accountId, $pas]);

        return $s->rowCount() === 1;
    }

    public function replaceRecoveryCodes(string $accountId, array $empreintes): void
    {
        $this->db->beginTransaction();
        try {
            $this->db->prepare('DELETE FROM recovery_codes WHERE account_id = ?')->execute([$accountId]);
            $s = $this->db->prepare('INSERT INTO recovery_codes (code_hash, account_id) VALUES (?, ?)');
            foreach ($empreintes as $e) {
                $s->execute([$e, $accountId]);
            }
            $this->db->commit();
        } catch (\Throwable $e) {
            $this->db->rollBack();
            throw $e;
        }
    }

    public function consumeRecoveryCode(string $accountId, string $empreinte, int $maintenant): bool
    {
        $s = $this->db->prepare('UPDATE recovery_codes SET utilise_a = ? WHERE code_hash = ? AND account_id = ? AND utilise_a IS NULL');
        $s->execute([$maintenant, $empreinte, $accountId]);

        return $s->rowCount() === 1;
    }

    public function reset(string $accountId): void
    {
        $this->db->prepare('DELETE FROM preauth_sessions WHERE account_id = ?')->execute([$accountId]);
        $this->db->prepare('DELETE FROM recovery_codes WHERE account_id = ?')->execute([$accountId]);
        $this->db->prepare('DELETE FROM second_factors WHERE account_id = ?')->execute([$accountId]);
    }

    public function openPreauth(string $empreinte, string $accountId, string $etape, int $jusqua): void
    {
        $this->db->prepare('DELETE FROM preauth_sessions WHERE expire_a < ?')->execute([$jusqua - 86400]);
        $this->db->prepare('INSERT INTO preauth_sessions (token_hash, account_id, etape, expire_a) VALUES (?, ?, ?, ?)')
            ->execute([$empreinte, $accountId, $etape, $jusqua]);
    }

    public function findPreauth(string $empreinte, int $maintenant): ?array
    {
        $s = $this->db->prepare('SELECT account_id, etape FROM preauth_sessions WHERE token_hash = ? AND expire_a >= ?');
        $s->execute([$empreinte, $maintenant]);
        $r = $s->fetch(PDO::FETCH_ASSOC);

        return is_array($r) ? ['accountId' => (string) $r['account_id'], 'etape' => (string) $r['etape']] : null;
    }

    public function consumePreauth(string $empreinte, int $maintenant): bool
    {
        $s = $this->db->prepare('DELETE FROM preauth_sessions WHERE token_hash = ? AND expire_a >= ?');
        $s->execute([$empreinte, $maintenant]);

        return $s->rowCount() === 1;
    }
}
