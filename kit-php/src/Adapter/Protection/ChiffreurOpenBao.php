<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Protection;

use TodoApp\Domain\Protection\ChiffrementIndisponibleException;
use TodoApp\Domain\Protection\ChiffrementIntegriteException;
use TodoApp\Domain\Protection\Chiffreur;
use TodoApp\Domain\Protection\CleDonnees;
use TodoApp\Domain\Protection\CleEnveloppee;

/**
 * Variante `openbao` : la clé maîtresse ne quitte jamais le moteur `transit` d'OpenBao.
 * `datakey/plaintext` engendre une clé de personne (rendue en clair ET enveloppée), `decrypt` la
 * désenveloppe, `rewrap` la réenveloppe sous la version courante sans la livrer.
 *
 * Accès : AppRole (`OPENBAO_ROLE_ID` + `OPENBAO_SECRET_ID`, jeton court obtenu au premier appel
 * de la requête), ou `OPENBAO_JETON` (mode dev du harnais seulement). Toute réponse autre que 2xx,
 * ou OpenBao injoignable : ChiffrementIndisponibleException (503). Ni le jeton, ni l'identifiant
 * secret, ni une clé ne sont écrits dans un message d'erreur.
 */
final class ChiffreurOpenBao implements Chiffreur
{
    private ?string $jeton;

    public function __construct(
        private readonly string $adresse,
        private readonly string $cle,
        ?string $jeton,
        private readonly ?string $roleId = null,
        private readonly ?string $secretId = null,
        private readonly int $delaiS = 5,
    ) {
        $this->jeton = $jeton;
    }

    public function variante(): string
    {
        return 'openbao';
    }

    public function nouvelleCle(): array
    {
        $data = $this->appeler('transit/datakey/plaintext/' . rawurlencode($this->cle), ['bits' => 256]);
        $octets = base64_decode((string) ($data['plaintext'] ?? ''), true);
        $enveloppe = (string) ($data['ciphertext'] ?? '');
        if ($octets === false || $enveloppe === '') {
            throw new ChiffrementIndisponibleException('réponse datakey incomplète');
        }

        return [new CleDonnees($octets), new CleEnveloppee($enveloppe)];
    }

    public function desenvelopper(CleEnveloppee $cle): CleDonnees
    {
        $data = $this->appeler('transit/decrypt/' . rawurlencode($this->cle), ['ciphertext' => $cle->valeur]);
        $octets = base64_decode((string) ($data['plaintext'] ?? ''), true);
        if ($octets === false) {
            throw new ChiffrementIntegriteException('clé désenveloppée illisible');
        }

        return new CleDonnees($octets);
    }

    public function chiffrerChamp(CleDonnees $cle, string $contexte, string $clair): string
    {
        return Aead::chiffrer($cle->octets(), $contexte, $clair);
    }

    public function dechiffrerChamp(CleDonnees $cle, string $contexte, string $chiffre): string
    {
        return Aead::dechiffrer($cle->octets(), $contexte, $chiffre);
    }

    public function reenvelopper(CleEnveloppee $cle): ?CleEnveloppee
    {
        $data = $this->appeler('transit/rewrap/' . rawurlencode($this->cle), ['ciphertext' => $cle->valeur]);
        $nouvelle = new CleEnveloppee((string) ($data['ciphertext'] ?? ''));

        if ($nouvelle->valeur === '') {
            throw new ChiffrementIntegriteException('réponse de rewrap sans enveloppe');
        }

        // Déjà sous la version courante (OpenBao rend tout de même une enveloppe neuve) : on garde
        // celle d'origine, aucune écriture inutile ; le passage est rejouable (comme kit-actix).
        return $nouvelle->versionMaitresse() === $cle->versionMaitresse() ? null : $nouvelle;
    }

    /**
     * `transit/hmac/<clé>-index/sha2-256` : la clé d'index ne quitte jamais OpenBao (importée sans
     * rotation par harness/secrets, droit `update` seul dans la politique AppRole).
     */
    public function indexer(string $contexte, string $valeur): string
    {
        $data = $this->appeler('transit/hmac/' . rawurlencode($this->cle . '-index') . '/sha2-256', ['input' => base64_encode($contexte . "\0" . $valeur)]);
        $index = $data['hmac'] ?? null;
        if (!is_string($index) || !str_starts_with($index, 'vault:')) {
            throw new ChiffrementIntegriteException('réponse de hmac illisible');
        }

        return $index;
    }

    /** @param array<string,mixed> $corps @return array<string,mixed> */
    private function appeler(string $chemin, array $corps): array
    {
        $jeton = $this->jeton ??= $this->connecter();
        [$code, $reponse] = $this->poster($chemin, $corps, $jeton);
        if ($code < 200 || $code >= 300 || !is_array($reponse['data'] ?? null)) {
            throw new ChiffrementIndisponibleException(sprintf('OpenBao a répondu %d sur %s', $code, strtok($chemin, '/')));
        }

        return $reponse['data'];
    }

    private function connecter(): string
    {
        if ($this->roleId === null || $this->secretId === null) {
            throw new ChiffrementIndisponibleException('aucun accès à OpenBao');
        }
        [$code, $reponse] = $this->poster('auth/approle/login', ['role_id' => $this->roleId, 'secret_id' => $this->secretId], null);
        $jeton = $reponse['auth']['client_token'] ?? null;
        if ($code !== 200 || !is_string($jeton) || $jeton === '') {
            throw new ChiffrementIndisponibleException(sprintf('connexion AppRole refusée (%d)', $code));
        }

        return $jeton;
    }

    /** @param array<string,mixed> $corps @return array{0:int,1:array<string,mixed>} */
    private function poster(string $chemin, array $corps, ?string $jeton): array
    {
        $c = curl_init($this->adresse . '/v1/' . $chemin);
        $entetes = ['Content-Type: application/json'];
        if ($jeton !== null) {
            $entetes[] = 'X-Vault-Token: ' . $jeton;
        }
        curl_setopt_array($c, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => json_encode($corps, JSON_THROW_ON_ERROR),
            CURLOPT_HTTPHEADER => $entetes,
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_CONNECTTIMEOUT => $this->delaiS,
            CURLOPT_TIMEOUT => $this->delaiS,
            CURLOPT_PROTOCOLS => CURLPROTO_HTTP | CURLPROTO_HTTPS,
            CURLOPT_FOLLOWLOCATION => false,
        ]);
        $brut = curl_exec($c);
        $code = (int) curl_getinfo($c, CURLINFO_RESPONSE_CODE);
        curl_close($c);
        if (!is_string($brut)) {
            throw new ChiffrementIndisponibleException('OpenBao injoignable');
        }
        $json = json_decode($brut, true);

        return [$code, is_array($json) ? $json : []];
    }
}
