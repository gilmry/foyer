<?php

declare(strict_types=1);

namespace TodoApp\Tests\Unit;

use PHPUnit\Framework\TestCase;
use TodoApp\Application\Identity\ConnecterIdentiteDeleguee;
use TodoApp\Config;
use TodoApp\Domain\Account\Account;
use TodoApp\Domain\Identity\ExternalIdentity;
use TodoApp\Domain\Identity\IdentiteDelegueeRefuseeException;
use TodoApp\Domain\Identity\OidcRules;
use TodoApp\Tests\Fakes\FakeAccountStore;
use TodoApp\Tests\Fakes\FakeClock;
use TodoApp\Tests\Fakes\FakeIdGenerator;

/** Identité déléguée (ADR-005) : règles pures, rattachement du compte, configuration en échec fermé. */
final class IdentiteDelegueeTest extends TestCase
{
    private const ISS = 'https://idp.exemple.test/realms/kit';
    private const CLIENT = 'todo-kit';
    private const NONCE = 'nonce-de-la-demande';
    private const MAINTENANT = 1_800_000_000;

    /** @return array<string,mixed> */
    private static function claims(array $sauf = []): array
    {
        return array_replace(['iss' => self::ISS, 'aud' => self::CLIENT, 'sub' => 'sujet-1', 'exp' => self::MAINTENANT + 300,
            'nonce' => self::NONCE, 'email' => 'Alice@Exemple.test', 'email_verified' => true], $sauf);
    }

    private static function verifier(array $claims): ExternalIdentity
    {
        return OidcRules::verifierRevendications($claims, self::ISS, self::CLIENT, self::NONCE, self::MAINTENANT);
    }

    /** @happy SEC-K50 — un jeton conforme rend l'identité (émetteur, sujet, courriel normalisé) */
    public function testRevendicationsConformes(): void
    {
        $id = self::verifier(self::claims());
        self::assertSame([self::ISS, 'sujet-1', 'alice@exemple.test'], [$id->issuer, $id->subject, $id->email]);
        self::assertSame('sujet-1', self::verifier(self::claims(['aud' => [self::CLIENT, 'autre'], 'azp' => self::CLIENT]))->subject);
        self::assertSame('sujet-1', self::verifier(self::claims(['exp' => self::MAINTENANT - OidcRules::TOLERANCE]))->subject);
    }

    /** @security SEC-K50 — émetteur, audience, partie autorisée, échéance, nonce, sujet et courriel sont exigés */
    public function testRevendicationsRefusees(): void
    {
        $refus = [
            'émetteur' => ['iss' => 'https://autre.exemple.test/realms/kit'],
            'audience' => ['aud' => 'autre-client'],
            'audience multiple sans azp' => ['aud' => [self::CLIENT, 'autre']],
            'échu' => ['exp' => self::MAINTENANT - OidcRules::TOLERANCE - 1],
            'sans échéance' => ['exp' => null],
            'nonce' => ['nonce' => 'rejoue'],
            'sans nonce' => ['nonce' => null],
            'courriel non vérifié' => ['email_verified' => false],
            'sans sujet' => ['sub' => ''],
            'sans courriel' => ['email' => null],
            'courriel invalide' => ['email' => 'pas-un-courriel'],
        ];
        foreach ($refus as $cas => $sauf) {
            try {
                self::verifier(self::claims($sauf));
                self::fail('accepté : ' . $cas);
            } catch (IdentiteDelegueeRefuseeException) {
                self::assertTrue(true);
            }
        }
    }

    /** @security SEC-K50 — signatures asymétriques seulement : ni `none`, ni HMAC */
    public function testAlgorithmesAdmis(): void
    {
        foreach (['RS256', 'ES256', 'PS256'] as $alg) {
            self::assertTrue(OidcRules::algorithmeAdmis($alg), $alg);
        }
        foreach (['none', 'HS256', 'HS512', '', null, 'rs256'] as $alg) {
            self::assertFalse(OidcRules::algorithmeAdmis($alg), var_export($alg, true));
        }
    }

    /** @edge SEC-K50 — PKCE S256 : base64url(SHA-256), sans bourrage (vecteur calculé hors PHP) ; l'état n'est gardé qu'en empreinte */
    public function testPkceEtEmpreinte(): void
    {
        self::assertSame('-fgnqanLy1n22EkRrW_yKJiNo6G9yUWL9P83uuQ0u2E', OidcRules::defiPkce('dBjftJeZ4CVP-mJ92K9KamRf7Di1uyB8vSb3-fKzdHg'));
        self::assertSame(hash('sha256', 'etat'), OidcRules::empreinteEtat('etat'));
        self::assertNotSame('etat', OidcRules::empreinteEtat('etat'));
    }

    /** @security SEC-K50 — jamais de rattachement par le courriel : un compte interne au même courriel reste distinct */
    public function testCompteDelegueDistinctDuCompteInterne(): void
    {
        $store = new FakeAccountStore();
        $interne = new Account('interne', 'alice@exemple.test', 'hachage', new \DateTimeImmutable());
        $store->add($interne);
        $connecter = new ConnecterIdentiteDeleguee($store, new FakeClock(), new FakeIdGenerator());

        $delegue = $connecter->execute(self::verifier(self::claims()));
        self::assertNotSame('interne', $delegue->id());
        self::assertSame('', $delegue->passwordHash(), 'le compte délégué n\'a pas de mot de passe');
        self::assertSame('interne', $store->findByEmail('alice@exemple.test')?->id(), 'findByEmail ne rend jamais le compte délégué');

        self::assertSame($delegue->id(), $connecter->execute(self::verifier(self::claims()))->id(), 'seconde connexion : même compte');
        self::assertNotSame($delegue->id(), $connecter->execute(self::verifier(self::claims(['sub' => 'sujet-2'])))->id(), 'autre sujet : autre compte');
    }

    /** @edge SEC-K50 — le compte retrouvé est rendu tel quel : rien n'est créé à la seconde connexion */
    public function testSecondeConnexionNeCreeRien(): void
    {
        $ids = new FakeIdGenerator();
        $connecter = new ConnecterIdentiteDeleguee(new FakeAccountStore(), new FakeClock(), $ids);
        self::assertSame('gen-1', $connecter->execute(self::verifier(self::claims()))->id());
        self::assertSame('gen-1', $connecter->execute(self::verifier(self::claims()))->id());
        self::assertSame('gen-2', $ids->uuid(), 'la seconde connexion n\'a tiré aucun identifiant');
    }

    /** @edge SEC-K50 — bornes de l'identité : émetteur et sujet jusqu'à 255 octets, courriel jusqu'à 190 caractères */
    public function testBornesDeLIdentite(): void
    {
        $long = str_repeat('s', ExternalIdentity::BORNE);
        self::assertSame($long, ExternalIdentity::of($long, 'sujet', 'a@exemple.test')->issuer);
        self::assertSame($long, ExternalIdentity::of(self::ISS, $long, 'a@exemple.test')->subject);
        // 190 caractères dont des lettres de deux octets : la borne compte des caractères.
        $courriel = str_repeat('é', 190 - strlen('@exemple.test')) . '@exemple.test';
        self::assertSame($courriel, ExternalIdentity::of(self::ISS, 'sujet', $courriel)->email);
        $refus = [
            'émetteur trop long' => [$long . 's', 'sujet', 'a@exemple.test'],
            'émetteur vide' => ['', 'sujet', 'a@exemple.test'],
            'sujet trop long' => [self::ISS, $long . 's', 'a@exemple.test'],
            'courriel trop long' => [self::ISS, 'sujet', 'é' . $courriel],
            'courriel vide' => [self::ISS, 'sujet', ''],
            'courriel suivi d\'un espace intérieur' => [self::ISS, 'sujet', 'a@exemple.test autre'],
        ];
        foreach ($refus as $cas => [$iss, $sub, $email]) {
            try {
                ExternalIdentity::of($iss, $sub, $email);
                self::fail('accepté : ' . $cas);
            } catch (IdentiteDelegueeRefuseeException) {
                self::assertTrue(true);
            }
        }
    }

    /** @edge SEC-K50 — une audience en liste d'un seul élément n'exige pas de partie autorisée */
    public function testAudienceUniqueEnListe(): void
    {
        self::assertSame('sujet-1', self::verifier(self::claims(['aud' => [self::CLIENT]]))->subject);
    }

    /** @negative SEC-K50 — identité déléguée incomplète, servie par vanilla ou en clair derrière https : refusée */
    public function testConfigurationOidcEnEchecFerme(): void
    {
        $root = sys_get_temp_dir() . '/kit-oidc-' . bin2hex(random_bytes(4));
        mkdir($root . '/src', 0700, true);
        $env = ['TODO_IDENTITE' => 'oidc', 'OIDC_ISSUER' => self::ISS, 'OIDC_CLIENT_ID' => self::CLIENT,
            'OIDC_CLIENT_SECRET' => 'secret-du-client', 'OIDC_REDIRECT_URI' => 'https://app.exemple.test/api/auth/oidc/callback',
            'KIT_PUBLIC_URL' => 'https://app.exemple.test', 'KIT_REGISTRATION' => 'open'];
        $poser = static function (array $env): void {
            foreach ($env as $k => $v) {
                putenv($v === null ? $k : $k . '=' . $v);
            }
        };
        try {
            $poser($env);
            $config = Config::load($root);
            self::assertSame('oidc', $config['identite']);
            self::assertSame('closed', $config['registration'], 'pas d\'inscription locale en identité déléguée');
            foreach ([['OIDC_CLIENT_SECRET' => null], ['OIDC_ISSUER' => null], ['TODO_HTTP' => 'vanilla'],
                ['OIDC_ISSUER' => 'http://idp.exemple.test/realms/kit'], ['TODO_IDENTITE' => 'ldap']] as $sauf) {
                $poser($env);
                $poser($sauf);
                try {
                    Config::load($root);
                    self::fail('accepté : ' . json_encode($sauf));
                } catch (\RuntimeException) {
                    self::assertTrue(true);
                }
                $poser(array_fill_keys(array_keys($sauf), null));
            }
        } finally {
            $poser(array_fill_keys(array_merge(array_keys($env), ['TODO_HTTP']), null));
            @rmdir($root . '/src');
            @rmdir($root);
        }
    }
}
