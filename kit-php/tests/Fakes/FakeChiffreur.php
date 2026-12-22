<?php

declare(strict_types=1);

namespace TodoApp\Tests\Fakes;

use TodoApp\Domain\Protection\ChiffrementIndisponibleException;
use TodoApp\Domain\Protection\ChiffrementIntegriteException;
use TodoApp\Domain\Protection\Chiffreur;
use TodoApp\Domain\Protection\CleDonnees;
use TodoApp\Domain\Protection\CleEnveloppee;

/**
 * Chiffreur de test, sans réseau : AEAD de libsodium (comme les adaptateurs), clé maîtresse en
 * mémoire VERSIONNÉE comme le transit d'OpenBao (`vault:vN:`), pour éprouver la rotation.
 * `$coupe` simule un service de clés injoignable ; `$desenveloppements` compte les appels.
 */
final class FakeChiffreur implements Chiffreur
{
    /** @var array<int,string> clé maîtresse par version */
    private array $maitresses;
    public int $version = 1;
    public bool $coupe = false;
    public int $desenveloppements = 0;

    public function __construct()
    {
        $this->maitresses = [1 => random_bytes(32)];
    }

    public function tourner(): void
    {
        $this->maitresses[++$this->version] = random_bytes(32);
    }

    public function variante(): string
    {
        return 'test';
    }

    public function nouvelleCle(): array
    {
        $this->joignable();
        $octets = random_bytes(32);

        return [new CleDonnees($octets), $this->envelopper($octets, $this->version)];
    }

    public function desenvelopper(CleEnveloppee $cle): CleDonnees
    {
        $this->joignable();
        $this->desenveloppements++;
        $v = $cle->versionMaitresse() ?? throw new ChiffrementIntegriteException('enveloppe sans version');
        $brut = base64_decode(substr($cle->valeur, strlen("vault:v{$v}:")), true);
        if ($brut === false || !isset($this->maitresses[$v])) {
            throw new ChiffrementIntegriteException('enveloppe illisible');
        }

        return new CleDonnees(self::ouvrir($this->maitresses[$v], 'enveloppe', $brut));
    }

    public function chiffrerChamp(CleDonnees $cle, string $contexte, string $clair): string
    {
        $nonce = random_bytes(SODIUM_CRYPTO_AEAD_XCHACHA20POLY1305_IETF_NPUBBYTES);

        return $nonce . sodium_crypto_aead_xchacha20poly1305_ietf_encrypt($clair, $contexte, $nonce, $cle->octets());
    }

    public function dechiffrerChamp(CleDonnees $cle, string $contexte, string $chiffre): string
    {
        return self::ouvrir($cle->octets(), $contexte, $chiffre);
    }

    public string $cleIndex = 'cle-d-index-de-test-32-octets!!!';

    public function indexer(string $contexte, string $valeur): string
    {
        $this->joignable();

        return 'vault:v1:' . base64_encode(hash_hmac('sha256', $contexte . "\0" . $valeur, $this->cleIndex, true));
    }

    public function reenvelopper(CleEnveloppee $cle): ?CleEnveloppee
    {
        $this->joignable();
        if ($cle->versionMaitresse() === $this->version) {
            return null;
        }
        $octets = $this->desenvelopper($cle)->octets();

        return $this->envelopper($octets, $this->version);
    }

    private function envelopper(string $octets, int $v): CleEnveloppee
    {
        $nonce = random_bytes(SODIUM_CRYPTO_AEAD_XCHACHA20POLY1305_IETF_NPUBBYTES);

        return new CleEnveloppee("vault:v{$v}:" . base64_encode($nonce . sodium_crypto_aead_xchacha20poly1305_ietf_encrypt($octets, 'enveloppe', $nonce, $this->maitresses[$v])));
    }

    private static function ouvrir(string $cle, string $contexte, string $chiffre): string
    {
        $n = SODIUM_CRYPTO_AEAD_XCHACHA20POLY1305_IETF_NPUBBYTES;
        $clair = strlen($chiffre) > $n ? sodium_crypto_aead_xchacha20poly1305_ietf_decrypt(substr($chiffre, $n), $contexte, substr($chiffre, 0, $n), $cle) : false;
        if ($clair === false) {
            throw new ChiffrementIntegriteException('chiffré altéré');
        }

        return $clair;
    }

    private function joignable(): void
    {
        if ($this->coupe) {
            throw new ChiffrementIndisponibleException('service de clés coupé');
        }
    }
}
