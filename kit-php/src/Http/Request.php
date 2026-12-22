<?php

declare(strict_types=1);

namespace TodoApp\Http;

/**
 * Requête HTTP minimale de l'adaptateur vanilla : méthode, chemin, corps JSON, jeton porteur, et,
 * pour l'identité déléguée (ADR-005), les cookies, l'origine et l'hôte.
 */
final class Request
{
    /**
     * @param array<string,string> $query
     * @param array<string,string> $cookies
     */
    public function __construct(
        private readonly string $method,
        private readonly string $path,
        private readonly string $rawBody,
        private readonly ?string $authorization = null,
        private readonly array $query = [],
        private readonly array $cookies = [],
        private readonly ?string $origin = null,
        private readonly ?string $host = null,
    ) {
    }

    public static function fromGlobals(): self
    {
        $method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
        $uri = $_SERVER['REQUEST_URI'] ?? '/';
        $path = parse_url($uri, PHP_URL_PATH) ?: '/';
        // En FastCGI, l'en-tête arrive par la réécriture de public/.htaccess (parfois préfixé REDIRECT_).
        $authorization = $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? null;
        parse_str((string) parse_url($uri, PHP_URL_QUERY), $query);

        return new self($method, $path, file_get_contents('php://input') ?: '', $authorization, array_filter($query, 'is_string'),
            array_filter($_COOKIE, 'is_string'), $_SERVER['HTTP_ORIGIN'] ?? null, $_SERVER['HTTP_HOST'] ?? null);
    }

    public function method(): string
    {
        return $this->method;
    }

    public function path(): string
    {
        return $this->path;
    }

    /** Valeur brute d'un paramètre de requête, ou null s'il est absent. */
    public function query(string $name): ?string
    {
        return $this->query[$name] ?? null;
    }

    public function queryInt(string $name, int $default): int
    {
        $value = $this->query[$name] ?? null;

        return $value !== null && preg_match('/^\d{1,9}$/', $value) ? (int) $value : $default;
    }

    /** Valeur d'un cookie, ou null. */
    public function cookie(string $name): ?string
    {
        return $this->cookies[$name] ?? null;
    }

    /** En-tête Origin (sans barre finale), chaîne vide s'il manque. */
    public function origin(): string
    {
        return rtrim((string) $this->origin, '/');
    }

    public function host(): string
    {
        return strtolower((string) $this->host);
    }

    /** La requête porte-t-elle un en-tête Authorization (aucun identifiant ambiant) ? */
    public function carriesAuthorization(): bool
    {
        return $this->authorization !== null && trim($this->authorization) !== '';
    }

    /** Méthode sûre (GET, HEAD, OPTIONS, TRACE) : rien n'y change d'état. */
    public function isSafe(): bool
    {
        return in_array(strtoupper($this->method), ['GET', 'HEAD', 'OPTIONS', 'TRACE'], true);
    }

    /** Jeton porteur de l'en-tête Authorization, ou null. */
    public function bearerToken(): ?string
    {
        if ($this->authorization !== null && preg_match('/^Bearer\s+([A-Za-z0-9._~+\/=-]+)$/i', trim($this->authorization), $m)) {
            return $m[1];
        }

        return null;
    }

    /**
     * Corps JSON décodé — désérialisation STRICTE : le corps doit être un objet JSON et ne porter
     * que les champs attendus. Un champ inconnu (dont un champ propriétaire) est refusé.
     *
     * @param list<string> $allowed
     * @return array<string,mixed>
     * @throws MalformedRequestException
     */
    public function json(array $allowed): array
    {
        if (trim($this->rawBody) === '') {
            throw new MalformedRequestException('Corps JSON attendu.');
        }
        $data = json_decode($this->rawBody, true);
        if (!is_array($data) || ($data !== [] && array_is_list($data))) {
            throw new MalformedRequestException('Le corps doit être un objet JSON.');
        }
        $unknown = array_diff(array_keys($data), $allowed);
        if ($unknown !== []) {
            throw new MalformedRequestException('Champ inconnu dans la requête.');
        }

        return $data;
    }
}
