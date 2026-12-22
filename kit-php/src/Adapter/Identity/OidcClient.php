<?php

declare(strict_types=1);

namespace TodoApp\Adapter\Identity;

use Firebase\JWT\JWK;
use Firebase\JWT\JWT;
use PDO;
use Throwable;
use TodoApp\Domain\Identity\ExternalIdentity;
use TodoApp\Domain\Identity\FournisseurIndisponibleException;
use TodoApp\Domain\Identity\IdentiteDeleguee;
use TodoApp\Domain\Identity\IdentiteDelegueeRefuseeException;
use TodoApp\Domain\Identity\OidcRules;

/**
 * Adaptateur d'authentification DÉLÉGUÉE — OpenID Connect (Keycloak, ou tout fournisseur
 * conforme), activé par `TODO_IDENTITE=oidc` (ADR-005 du kit). Même conduite que kit-actix
 * (src/adapter/oidc.rs) et kit-fastapi (app/adapter/identity/oidc.py).
 *
 * Flux « code d'autorisation » avec PKCE (S256), mené par le serveur : le navigateur ne voit ni le
 * code échangé, ni le jeton d'identité, ni le secret du client. La SIGNATURE du jeton d'identité est
 * vérifiée par firebase/php-jwt (BSD-3-Clause), contre les clés publiques du fournisseur, aux
 * seuls algorithmes asymétriques ; émetteur, audience, échéance et nonce par OidcRules.
 *
 * PHP ne garde rien entre deux requêtes : découverte et clés publiques sont relues à chaque
 * départ et à chaque retour (rien à invalider à la rotation des clés). Les demandes en cours
 * (état en empreinte, vérificateur PKCE, nonce) vivent dans la table `oidc_requests` (migration
 * 0009), consommées d'un seul geste.
 */
final class OidcClient implements IdentiteDeleguee
{
    private const DELAI = 10;

    /** @var array<string,mixed>|null */
    private ?array $decouverte = null;

    /**
     * @param string $interne base de l'émetteur vue par le SERVEUR (réseau interne d'un cluster) ;
     *                        vide : l'émetteur public lui-même
     */
    public function __construct(
        private readonly PDO $db,
        private readonly string $issuer,
        private readonly string $clientId,
        #[\SensitiveParameter] private readonly string $clientSecret,
        private readonly string $redirectUri,
        private readonly string $interne = '',
    ) {
    }

    public function commencer(): string
    {
        $d = $this->decouverte();
        $etat = self::alea();
        $verificateur = self::alea();
        $nonce = self::alea();
        $maintenant = time();
        $this->db->prepare('DELETE FROM oidc_requests WHERE expires_at <= ?')->execute([$maintenant]);
        $this->db->prepare('INSERT INTO oidc_requests (state_digest, code_verifier, nonce, expires_at) VALUES (?, ?, ?, ?)')
            ->execute([OidcRules::empreinteEtat($etat), $verificateur, $nonce, $maintenant + OidcRules::DUREE_DEMANDE]);
        $parametres = http_build_query([
            'response_type' => 'code', 'client_id' => $this->clientId, 'redirect_uri' => $this->redirectUri,
            'scope' => 'openid email', 'state' => $etat, 'nonce' => $nonce,
            'code_challenge' => OidcRules::defiPkce($verificateur), 'code_challenge_method' => 'S256',
        ], '', '&', PHP_QUERY_RFC3986);
        $fin = (string) $d['authorization_endpoint'];

        return $fin . (str_contains($fin, '?') ? '&' : '?') . $parametres;
    }

    public function terminer(string $code, string $etat): ExternalIdentity
    {
        if ($code === '' || $etat === '' || strlen($code) > 2048 || strlen($etat) > 128) {
            throw new IdentiteDelegueeRefuseeException('code ou état absent');
        }
        [$verificateur, $nonce] = $this->consommer(OidcRules::empreinteEtat($etat));
        $d = $this->decouverte();
        $jetons = $this->json($this->versInterne((string) $d['token_endpoint']), http_build_query([
            'grant_type' => 'authorization_code', 'code' => $code,
            'redirect_uri' => $this->redirectUri, 'code_verifier' => $verificateur,
        ], '', '&', PHP_QUERY_RFC3986), [
            'Content-Type: application/x-www-form-urlencoded',
            'Authorization: Basic ' . base64_encode(rawurlencode($this->clientId) . ':' . rawurlencode($this->clientSecret)),
        ]);
        $jeton = $jetons['id_token'] ?? null;
        if (!is_string($jeton)) {
            throw new IdentiteDelegueeRefuseeException('réponse sans jeton d\'identité');
        }

        return OidcRules::verifierRevendications($this->signatureVerifiee($d, $jeton), $this->issuer, $this->clientId, $nonce, time());
    }

    public function adresseDeFinDeSession(): ?string
    {
        try {
            $fin = $this->decouverte()['end_session_endpoint'] ?? null;
        } catch (FournisseurIndisponibleException | IdentiteDelegueeRefuseeException) {
            return null;
        }
        if (!is_string($fin) || $fin === '') {
            return null;
        }

        return $fin . (str_contains($fin, '?') ? '&' : '?') . http_build_query(['client_id' => $this->clientId], '', '&', PHP_QUERY_RFC3986);
    }

    /**
     * @param array<string,mixed> $d
     * @return array<string,mixed>
     */
    private function signatureVerifiee(array $d, string $jeton): array
    {
        try {
            $jeu = $this->json($this->versInterne((string) $d['jwks_uri']));
        } catch (IdentiteDelegueeRefuseeException $e) {
            throw new FournisseurIndisponibleException($e->getMessage());
        }

        return self::verifierSignature($jeu, $jeton);
    }

    /**
     * Signature seulement, contre le jeu de clés publiques du fournisseur, aux algorithmes
     * asymétriques ; les revendications sont jugées ensuite par OidcRules (échéance comprise).
     * Rejouée par le gate `integration` sur des jetons forgés.
     *
     * @param array<string,mixed> $jeu JWKS du fournisseur
     * @return array<string,mixed>
     */
    public static function verifierSignature(array $jeu, string $jeton): array
    {
        $parties = explode('.', $jeton);
        $entete = count($parties) === 3 ? json_decode((string) base64_decode(strtr($parties[0], '-_', '+/'), true), true) : null;
        if (!is_array($entete) || !OidcRules::algorithmeAdmis($entete['alg'] ?? null)) {
            throw new IdentiteDelegueeRefuseeException('algorithme refusé ou jeton illisible');
        }
        $cles = self::clesDeSignature($jeu);
        if (!is_string($entete['kid'] ?? null) || !isset($cles[$entete['kid']])) {
            throw new IdentiteDelegueeRefuseeException('clé de signature inconnue');
        }
        $avant = JWT::$leeway;
        JWT::$leeway = OidcRules::TOLERANCE;
        try {
            $claims = JWT::decode($jeton, $cles);
        } catch (Throwable $e) {
            throw new IdentiteDelegueeRefuseeException('jeton d\'identité refusé (' . $e::class . ')');
        } finally {
            JWT::$leeway = $avant;
        }

        return json_decode((string) json_encode($claims), true) ?: [];
    }

    /** @return array{0:string,1:string} vérificateur PKCE et nonce de la demande consommée */
    private function consommer(string $empreinte): array
    {
        // Lecture verrouillée puis suppression, dans une transaction : deux retours simultanés
        // n'en admettent qu'un (MariaDB n'a pas DELETE … RETURNING sur toutes les versions servies).
        $this->db->beginTransaction();
        try {
            $s = $this->db->prepare('SELECT code_verifier, nonce, expires_at FROM oidc_requests WHERE state_digest = ? FOR UPDATE');
            $s->execute([$empreinte]);
            $ligne = $s->fetch(PDO::FETCH_ASSOC);
            if ($ligne !== false) {
                $this->db->prepare('DELETE FROM oidc_requests WHERE state_digest = ?')->execute([$empreinte]);
            }
            $this->db->commit();
        } catch (Throwable $e) {
            $this->db->rollBack();
            throw $e;
        }
        if ($ligne === false) {
            throw new IdentiteDelegueeRefuseeException('demande inconnue ou déjà utilisée');
        }
        if ((int) $ligne['expires_at'] <= time()) {
            throw new IdentiteDelegueeRefuseeException('demande échue');
        }

        return [(string) $ligne['code_verifier'], (string) $ligne['nonce']];
    }

    /** @return array<string,mixed> */
    private function decouverte(): array
    {
        if ($this->decouverte !== null) {
            return $this->decouverte;
        }
        try {
            $d = $this->json($this->versInterne($this->issuer . '/.well-known/openid-configuration'));
        } catch (IdentiteDelegueeRefuseeException $e) {
            throw new FournisseurIndisponibleException($e->getMessage());
        }
        if (rtrim((string) ($d['issuer'] ?? ''), '/') !== $this->issuer) {
            throw new IdentiteDelegueeRefuseeException('émetteur annoncé par le fournisseur différent d\'OIDC_ISSUER');
        }
        foreach (['authorization_endpoint', 'token_endpoint', 'jwks_uri'] as $champ) {
            if (!is_string($d[$champ] ?? null)) {
                throw new IdentiteDelegueeRefuseeException('découverte sans ' . $champ);
            }
        }

        return $this->decouverte = $d;
    }

    /**
     * Clés publiques de SIGNATURE seulement : RSA ou EC, algorithme admis (la clé de chiffrement
     * RSA-OAEP de Keycloak et toute clé symétrique sont écartées).
     *
     * @param array<string,mixed> $jeu
     * @return array<string,\Firebase\JWT\Key>
     */
    private static function clesDeSignature(array $jeu): array
    {
        $retenues = array_values(array_filter(is_array($jeu['keys'] ?? null) ? $jeu['keys'] : [], static fn (mixed $k): bool
            => is_array($k) && in_array($k['kty'] ?? null, ['RSA', 'EC'], true) && ($k['use'] ?? 'sig') === 'sig'
                && OidcRules::algorithmeAdmis($k['alg'] ?? null) && is_string($k['kid'] ?? null)));
        try {
            return $retenues === [] ? [] : JWK::parseKeySet(['keys' => $retenues]);
        } catch (Throwable $e) {
            throw new IdentiteDelegueeRefuseeException('clés publiques illisibles (' . $e::class . ')');
        }
    }

    private function versInterne(string $url): string
    {
        return $this->interne !== '' && str_starts_with($url, $this->issuer) ? $this->interne . substr($url, strlen($this->issuer)) : $url;
    }

    /**
     * @param list<string> $entetes
     * @return array<string,mixed>
     */
    private function json(string $url, ?string $corps = null, array $entetes = []): array
    {
        $c = curl_init($url);
        curl_setopt_array($c, [
            CURLOPT_RETURNTRANSFER => true, CURLOPT_FOLLOWLOCATION => false, CURLOPT_TIMEOUT => self::DELAI,
            CURLOPT_CONNECTTIMEOUT => self::DELAI, CURLOPT_PROTOCOLS => CURLPROTO_HTTP | CURLPROTO_HTTPS,
            CURLOPT_HTTPHEADER => array_merge(['Accept: application/json'], $entetes),
        ]);
        if ($corps !== null) {
            curl_setopt($c, CURLOPT_POST, true);
            curl_setopt($c, CURLOPT_POSTFIELDS, $corps);
        }
        $reponse = curl_exec($c);
        $statut = (int) curl_getinfo($c, CURLINFO_RESPONSE_CODE);
        $erreur = curl_errno($c);
        curl_close($c);
        if ($reponse === false || $erreur !== 0 || $statut === 0) {
            throw new FournisseurIndisponibleException('fournisseur injoignable (curl ' . $erreur . ')');
        }
        if ($statut >= 500) {
            throw new FournisseurIndisponibleException('le fournisseur a répondu ' . $statut);
        }
        if ($statut !== 200) {
            throw new IdentiteDelegueeRefuseeException('le fournisseur a répondu ' . $statut);
        }
        $donnees = json_decode((string) $reponse, true);
        if (!is_array($donnees)) {
            throw new IdentiteDelegueeRefuseeException('réponse illisible du fournisseur');
        }

        return $donnees;
    }

    private static function alea(): string
    {
        return rtrim(strtr(base64_encode(random_bytes(32)), '+/', '-_'), '=');
    }
}
