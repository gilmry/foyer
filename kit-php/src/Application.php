<?php

declare(strict_types=1);

namespace TodoApp;

use TodoApp\Adapter\Account\FixedCurrentUser;
use TodoApp\Adapter\Services;
use TodoApp\Application\Account\FermerSession;
use TodoApp\Application\Account\IssueAccessToken;
use TodoApp\Application\Account\OuvrirSession;
use TodoApp\Application\Account\ResolveAccessToken;
use TodoApp\Application\Account\ResoudreSession;
use TodoApp\Application\Account\RevokeAccessToken;
use TodoApp\Application\Identity\ConnecterIdentiteDeleguee;
use TodoApp\Application\Todo\CreateTodo;
use TodoApp\Application\Todo\DeleteTodo;
use TodoApp\Application\Todo\GetTodo;
use TodoApp\Application\Todo\ListTodos;
use TodoApp\Application\Todo\ToggleTodo;
use TodoApp\Domain\Account\AuthenticationRequiredException;
use TodoApp\Domain\Account\CurrentUser;
use TodoApp\Domain\Identity\FournisseurIndisponibleException;
use TodoApp\Domain\Identity\IdentiteDelegueeRefuseeException;
use TodoApp\Domain\Todo\TodoNotFoundException;
use TodoApp\Domain\Todo\TodoValidationException;
use TodoApp\Http\MalformedRequestException;
use TodoApp\Http\Origine;
use TodoApp\Http\Problem;
use TodoApp\Http\Request;
use TodoApp\Http\Response;

/**
 * Adaptateur HTTP vanilla — routeur maison, sans Composer. Câble les routes REST du périmètre
 * Todo vers les MÊMES cas d'usage que l'adaptateur API Platform, sous le même contrat OpenAPI.
 *
 * Authentification en identité interne : JETON PORTEUR seulement, vérifié contre la table
 * `access_tokens` (ADR-001 §6) : ni session, ni connexion par mot de passe, ni inscription, ni
 * émission de jeton. En identité déléguée (`TODO_IDENTITE=oidc`, ADR-005), le même contrat
 * qu'apiplatform : navigations vers le fournisseur et retour, session par cookie HttpOnly gardée en
 * base (`web_sessions`, SEC-K51), émission d'un jeton porteur depuis une session récente,
 * déconnexion qui rend l'adresse de fin de session du fournisseur ; connexion par mot de passe,
 * inscription et second facteur du kit fermés (403).
 */
final class Application
{
    /**
     * Opérations du contrat que cet adaptateur SERT, et le schéma de sécurité qu'il y applique
     * (`null` : ouverte). Le routeur refuse en 404 toute autre opération avant d'en chercher le
     * code : la liste ne peut pas taire une route servie. Le gate `verify` (C1) vérifie que chacune
     * est au contrat ; la cible jetable en tire le contrat servi (fuzz, DAST). Login, inscription
     * et émission de jeton n'y sont pas, par décision (ADR-001 §6).
     *
     * @var list<array{0:string,1:string,2:null|string|list<string>}>
     */
    public const OPERATIONS = [
        ['get', '/api/health', null],
        ['get', '/api/auth/config', null],
        ['get', '/api/me', 'bearerToken'],
        ['delete', '/api/tokens/current', 'bearerToken'],
        ['get', '/api/todos', 'bearerToken'],
        ['post', '/api/todos', 'bearerToken'],
        ['get', '/api/todos/{id}', 'bearerToken'],
        ['patch', '/api/todos/{id}', 'bearerToken'],
        ['delete', '/api/todos/{id}', 'bearerToken'],
    ];

    /**
     * Les opérations servies en identité déléguée (ADR-005), jugées de même par le gate `verify`
     * (C1). Une liste de schémas : l'un ou l'autre. La connexion par mot de passe, l'inscription
     * et le second facteur du kit n'y sont pas : fermés en 403 avant tout routage.
     *
     * @var list<array{0:string,1:string,2:null|string|list<string>}>
     */
    public const OPERATIONS_DELEGUEES = [
        ['get', '/api/health', null],
        ['get', '/api/auth/config', null],
        ['get', '/api/auth/oidc/start', null],
        ['get', '/api/auth/oidc/callback', null],
        ['get', '/api/me', ['sessionCookie', 'bearerToken']],
        ['post', '/api/logout', 'sessionCookie'],
        ['post', '/api/tokens', 'sessionCookie'],
        ['delete', '/api/tokens/current', 'bearerToken'],
        ['get', '/api/todos', ['sessionCookie', 'bearerToken']],
        ['post', '/api/todos', ['sessionCookie', 'bearerToken']],
        ['get', '/api/todos/{id}', ['sessionCookie', 'bearerToken']],
        ['patch', '/api/todos/{id}', ['sessionCookie', 'bearerToken']],
        ['delete', '/api/todos/{id}', ['sessionCookie', 'bearerToken']],
    ];

    /** Le cookie de session : le même nom que celui d'apiplatform. */
    public const SESSION_COOKIE = 'kit_session';

    /** Fermées en identité déléguée : le compte naît et s'authentifie chez le fournisseur. */
    private const FERMEES_EN_OIDC = '#^/api/(login|register|auth/second-factor(/.*)?)$#';

    public function __construct(private readonly Services $services)
    {
    }

    public function handle(): void
    {
        $request = Request::fromGlobals();
        try {
            $this->route($request);
        } catch (AuthenticationRequiredException) {
            Response::problem(401, $this->delegue() ? 'Session ou jeton porteur requis.' : 'Jeton porteur requis.');
        } catch (MalformedRequestException $e) {
            Response::problem(400, $e->getMessage());
        } catch (TodoValidationException $e) {
            Response::problem(422, null, array_map(
                static fn (string $message): array => ['propertyPath' => 'title', 'message' => $message],
                $e->errors(),
            ));
        } catch (TodoNotFoundException) {
            Response::problem(404, 'Ressource introuvable.');
        } catch (\Throwable $e) {
            // Aucune trace dans la réponse ; la classe de l'erreur va au journal du serveur.
            error_log('kit-php (vanilla) : ' . $e::class);
            Response::problem(Problem::isDatabaseFailure($e) ? 503 : 500);
        }
    }

    private function route(Request $r): void
    {
        $m = $r->method();
        $p = rtrim($r->path(), '/') ?: '/';
        $config = $this->services->config();
        $delegue = $this->delegue();

        if ($p === '/api/health' && $m === 'GET') {
            $this->services->pdo()->query('SELECT 1');
            Response::json([
                'status' => 'ok',
                'version' => $config['version'],
                'http' => 'vanilla',
                'persistence' => $config['persistence'],
                'auth' => $delegue ? ['session', 'bearer'] : ['bearer'],
                'registration' => 'closed',
            ] + ($delegue ? ['secondFactor' => 'delegue'] : []));

            return;
        }

        if ($p === '/api/auth/config' && $m === 'GET') {
            // Mode d'identité (ADR-005) : l'îlot y choisit son écran ; vanilla n'inscrit jamais.
            Response::json(['mode' => $delegue ? 'oidc' : 'interne', 'registration' => false]);

            return;
        }

        if ($delegue) {
            if ($this->routeDeleguee($r, $m, $p)) {
                return;
            }
        } elseif (str_starts_with($p, '/api/auth/oidc/')) {
            // Identité interne : les routes de la connexion déléguée n'existent pas (comme apiplatform).
            Response::problem(404, 'Ressource introuvable.');

            return;
        }

        // Tout le reste de /api exige une identité : elle est établie AVANT le routage, pour que
        // la réponse sans identité soit 401 quelle que soit la route (existante ou non).
        $user = $this->authenticate($r);
        $accountId = $user->id();

        if (!self::servie($m, $p, $delegue)) {
            Response::problem(404, 'Ressource introuvable.');

            return;
        }

        if ($p === '/api/me' && $m === 'GET') {
            $account = $this->services->accounts()->findById($accountId);
            if ($account === null) {
                throw new AuthenticationRequiredException();
            }
            Response::json($account->toView());

            return;
        }
        if ($p === '/api/tokens/current' && $m === 'DELETE') {
            if ($r->bearerToken() === null) {
                // Session déléguée sans jeton : rien à révoquer (400, comme apiplatform).
                throw new MalformedRequestException('Aucun jeton porteur.');
            }
            (new RevokeAccessToken($this->services->tokens(), $this->services->tokenFingerprint()))->execute((string) $r->bearerToken());
            Response::noContent();

            return;
        }
        if ($p === '/api/todos' && $m === 'GET') {
            $uc = new ListTodos($this->services->todos(), $user);
            $limit = $r->queryInt('limit', ListTodos::DEFAULT_LIMIT);
            if (!self::limitConforme($r->query('limit'))) {
                // Même réponse que l'adaptateur de référence : une valeur hors contrat est refusée,
                // jamais remplacée en silence par le défaut (un sondeur y lirait une expression évaluée).
                Response::problem(422, null, [['propertyPath' => 'limit', 'message' => 'Entier de 1 à ' . ListTodos::MAX_LIMIT . ' attendu.']]);

                return;
            }
            Response::json($uc->execute($limit, $r->queryInt('offset', 0)));

            return;
        }
        if ($p === '/api/todos' && $m === 'POST') {
            $uc = new CreateTodo($this->services->todos(), $this->services->clock(), $this->services->ids(), $user);
            $input = $r->json(['title']);
            if (array_key_exists('title', $input) && !is_string($input['title'])) {
                throw new MalformedRequestException('Le libellé doit être une chaîne.');
            }
            Response::json($uc->execute($input)->toView(), 201);

            return;
        }
        if (preg_match('#^/api/todos/([^/]+)$#', $p, $x)) {
            $id = rawurldecode($x[1]);
            if ($m === 'GET') {
                Response::json((new GetTodo($this->services->todos(), $user))->execute($id)->toView());

                return;
            }
            if ($m === 'PATCH') {
                $uc = new ToggleTodo($this->services->todos(), $this->services->clock(), $user);
                Response::json($uc->execute($id)->toView());

                return;
            }
            if ($m === 'DELETE') {
                (new DeleteTodo($this->services->todos(), $user))->execute($id);
                Response::noContent();

                return;
            }
        }

        Response::problem(404, 'Ressource introuvable.');
    }

    private function authenticate(Request $r): CurrentUser
    {
        $token = $r->bearerToken();
        if ($token === null) {
            // Sans en-tête Authorization, la session déléguée (cookie) ; un en-tête présent mais
            // illisible n'y retombe pas : il est refusé, comme sur apiplatform.
            return new FixedCurrentUser($this->delegue() && !$r->carriesAuthorization()
                ? $this->resoudreSession()->execute($r->cookie(self::SESSION_COOKIE)) : null);
        }
        $resolve = new ResolveAccessToken($this->services->tokens(), $this->services->clock(), $this->services->tokenFingerprint());
        $id = $resolve->execute($token);
        // Le compte doit encore exister et se lire : restauré d'une sauvegarde après son effacement,
        // sa clé détruite le rend introuvable (SEC-K49), et son jeton restauré n'ouvre plus rien.
        // apiplatform fait de même en chargeant l'utilisateur. La clé ouverte ici sert à la requête.
        if ($id !== null && $this->services->accounts()->findById($id) === null) {
            $id = null;
        }

        return new FixedCurrentUser($id);
    }

    /**
     * Identité déléguée (ADR-005) : routes fermées, contrôle d'origine, navigations, déconnexion et
     * émission de jeton. Rend vrai si la requête a reçu sa réponse.
     */
    private function routeDeleguee(Request $r, string $m, string $p): bool
    {
        $config = $this->services->config();
        if (preg_match(self::FERMEES_EN_OIDC, $p) === 1) {
            Response::problem(403, 'Identité déléguée : connexion par le fournisseur d\'identité seulement.');

            return true;
        }
        // CSRF (SEC-K51) : une requête non sûre sans en-tête Authorization ne peut s'authentifier
        // que par le cookie ; son origine doit être admise, sinon 403 avant toute autre chose.
        if (!$r->isSafe() && !$r->carriesAuthorization()
            && !Origine::admise($r->origin(), (string) $config['public_url'], $r->host())) {
            Response::problem(403, 'Origine de la requête refusée.');

            return true;
        }
        if ($p === '/api/auth/oidc/start' && $m === 'GET') {
            try {
                Response::redirect($this->services->identiteDeleguee()->commencer());
            } catch (FournisseurIndisponibleException | IdentiteDelegueeRefuseeException) {
                error_log('kit-php (vanilla) : connexion déléguée impossible au départ, fournisseur injoignable');
                Response::problem(503, 'Le service de connexion est indisponible.');
            }

            return true;
        }
        if ($p === '/api/auth/oidc/callback' && $m === 'GET') {
            $this->retourDuFournisseur($r);

            return true;
        }
        if ($p === '/api/logout' && $m === 'POST') {
            // Comme le pare-feu d'apiplatform : sans session valide, 401 (rien à fermer).
            if ($r->carriesAuthorization() || $this->resoudreSession()->execute($r->cookie(self::SESSION_COOKIE)) === null) {
                throw new AuthenticationRequiredException();
            }
            (new FermerSession($this->services->sessions(), $this->services->tokenFingerprint()))->execute($r->cookie(self::SESSION_COOKIE));
            Response::sessionCookie(self::SESSION_COOKIE, '', Config::isHttps($config));
            Response::json(['endSessionUrl' => $this->services->identiteDeleguee()->adresseDeFinDeSession()]);

            return true;
        }
        if ($p === '/api/tokens' && $m === 'POST') {
            // Le jeton porteur ne naît que d'une session récente (ADR-003), jamais d'un autre jeton.
            $id = $r->carriesAuthorization() ? null : $this->resoudreSession()->execute($r->cookie(self::SESSION_COOKIE), true);
            if ($id === null) {
                throw new AuthenticationRequiredException();
            }
            $issued = (new IssueAccessToken($this->services->tokens(), $this->services->tokenGenerator(), $this->services->clock(),
                $this->services->tokenFingerprint()))->execute($id);
            Response::json(['token' => $issued['token'], 'expiresAt' => $issued['expiresAt']->format(DATE_ATOM)], 201);

            return true;
        }

        return false;
    }

    /**
     * Retour du fournisseur : session ouverte et accueil, ou accueil marqué `#connexion-refusee` /
     * `#connexion-indisponible`, sans détail ni cookie. Le journal n'en garde que l'issue.
     */
    private function retourDuFournisseur(Request $r): void
    {
        try {
            $identite = $this->services->identiteDeleguee()->terminer((string) $r->query('code'), (string) $r->query('state'));
            $compte = (new ConnecterIdentiteDeleguee($this->services->accounts(), $this->services->clock(), $this->services->ids()))
                ->execute($identite);
        } catch (IdentiteDelegueeRefuseeException) {
            error_log('kit-php (vanilla) : connexion déléguée refusée');
            Response::redirect('/#connexion-refusee');

            return;
        } catch (FournisseurIndisponibleException) {
            error_log('kit-php (vanilla) : connexion déléguée impossible, fournisseur injoignable');
            Response::redirect('/#connexion-indisponible');

            return;
        }
        $config = $this->services->config();
        $session = (new OuvrirSession($this->services->sessions(), $this->services->tokenGenerator(), $this->services->clock(),
            $this->services->tokenFingerprint(), (int) $config['session_idle'], (int) $config['session_max']))->execute($compte->id());
        Response::sessionCookie(self::SESSION_COOKIE, $session, Config::isHttps($config));
        error_log('kit-php (vanilla) : connexion déléguée acceptée');
        Response::redirect('/');
    }

    private function resoudreSession(): ResoudreSession
    {
        $config = $this->services->config();

        return new ResoudreSession($this->services->sessions(), $this->services->accounts(), $this->services->clock(),
            $this->services->tokenFingerprint(), (int) $config['session_idle'], (int) $config['session_max']);
    }

    private function delegue(): bool
    {
        return ($this->services->config()['identite'] ?? 'interne') === 'oidc';
    }

    /** `limit` absent, ou entier de 1 à ListTodos::MAX_LIMIT écrit en chiffres (contrat). */
    private static function limitConforme(?string $valeur): bool
    {
        return $valeur === null
            || (preg_match('/^\d{1,9}$/', $valeur) === 1 && (int) $valeur >= 1 && (int) $valeur <= ListTodos::MAX_LIMIT);
    }

    /**
     * L'opération (méthode, chemin reçu) est-elle servie (OPERATIONS, ou OPERATIONS_DELEGUEES en
     * identité déléguée) ? Un paramètre de chemin vaut un segment.
     */
    public static function servie(string $methode, string $chemin, bool $delegue = false): bool
    {
        foreach ($delegue ? self::OPERATIONS_DELEGUEES : self::OPERATIONS as [$verbe, $gabarit]) {
            $motif = '#^' . preg_replace('#\\\{[^/]+\\\}#', '[^/]+', preg_quote($gabarit, '#')) . '$#';
            if (strtolower($methode) === $verbe && preg_match($motif, $chemin) === 1) {
                return true;
            }
        }

        return false;
    }

    /** Les opérations servies, en fragment OpenAPI (chemins, verbes, sécurité effective : une alternative par schéma). */
    public static function openapiServi(bool $delegue = false): array
    {
        $paths = [];
        foreach ($delegue ? self::OPERATIONS_DELEGUEES : self::OPERATIONS as [$verbe, $gabarit, $schemas]) {
            $paths[$gabarit][$verbe] = ['security' => array_map(static fn (string $s): array => [$s => []], (array) $schemas)];
        }

        return ['openapi' => '3.1.0', 'paths' => $paths];
    }
}
