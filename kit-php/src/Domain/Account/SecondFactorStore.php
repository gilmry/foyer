<?php

declare(strict_types=1);

namespace TodoApp\Domain\Account;

/** Second facteur, codes de récupération et sessions partielles (ADR-003). */
interface SecondFactorStore
{
    public function find(string $accountId): ?SecondFactor;

    /** Pose (ou remplace) un enrôlement en attente ; sans effet sur un facteur actif. */
    public function startEnrolment(string $accountId, string $secretChiffre, int $jusqua): void;

    /** Active l'enrôlement en attente et non échu ; un seul succès. */
    public function activate(string $accountId, int $pas, int $maintenant): bool;

    /** Retient le pas accepté s'il dépasse le dernier ; un seul succès par pas (rejeu). */
    public function advance(string $accountId, int $pas): bool;

    /** @param list<string> $empreintes */
    public function replaceRecoveryCodes(string $accountId, array $empreintes): void;

    /** Un code sert une fois. */
    public function consumeRecoveryCode(string $accountId, string $empreinte, int $maintenant): bool;

    /** Supprime le facteur, l'enrôlement, les codes et les sessions partielles du compte. */
    public function reset(string $accountId): void;

    public function openPreauth(string $empreinte, string $accountId, string $etape, int $jusqua): void;

    /** @return array{accountId:string,etape:string}|null */
    public function findPreauth(string $empreinte, int $maintenant): ?array;

    /** Consomme la session partielle : un seul succès, même sous des requêtes simultanées. */
    public function consumePreauth(string $empreinte, int $maintenant): bool;
}
