<?php

declare(strict_types=1);

namespace TodoApp;

use TodoApp\Adapter\Account\FixedCurrentUser;
use TodoApp\Adapter\Services;
use TodoApp\Application\Account\ResolveAccessToken;
use TodoApp\Application\Account\RevokeAccessToken;
use TodoApp\Application\Todo\CreateTodo;
use TodoApp\Application\Todo\DeleteTodo;
use TodoApp\Application\Todo\GetTodo;
use TodoApp\Application\Todo\ListTodos;
use TodoApp\Application\Todo\ToggleTodo;
use TodoApp\Domain\Account\AuthenticationRequiredException;
use TodoApp\Domain\Account\CurrentUser;
use TodoApp\Domain\Todo\TodoNotFoundException;
use TodoApp\Domain\Todo\TodoValidationException;
use TodoApp\Http\MalformedRequestException;
use TodoApp\Http\Problem;
use TodoApp\Http\Request;
use TodoApp\Http\Response;

/**
 * Adaptateur HTTP vanilla — routeur maison, sans Composer. Câble les routes REST du périmètre
 * Todo vers les MÊMES cas d'usage que l'adaptateur API Platform, sous le même contrat OpenAPI.
 *
 * Authentification : JETON PORTEUR seulement, vérifié contre la table `access_tokens` (ADR-001).
 * Cet adaptateur n'ouvre pas de session, ne connecte pas par mot de passe, n'inscrit pas et
 * n'émet pas de jeton : ces routes n'y existent pas.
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
     * @var list<array{0:string,1:string,2:?string}>
     */
    public const OPERATIONS = [
        ['get', '/api/health', null],
        ['get', '/api/me', 'bearerToken'],
        ['delete', '/api/tokens/current', 'bearerToken'],
        ['get', '/api/todos', 'bearerToken'],
        ['post', '/api/todos', 'bearerToken'],
        ['get', '/api/todos/{id}', 'bearerToken'],
        ['patch', '/api/todos/{id}', 'bearerToken'],
        ['delete', '/api/todos/{id}', 'bearerToken'],
    ];

    public function __construct(private readonly Services $services)
    {
    }

    public function handle(): void
    {
        $request = Request::fromGlobals();
        try {
            $this->route($request);
        } catch (AuthenticationRequiredException) {
            Response::problem(401, 'Jeton porteur requis.');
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

        if ($p === '/api/health' && $m === 'GET') {
            $this->services->pdo()->query('SELECT 1');
            Response::json([
                'status' => 'ok',
                'version' => $config['version'],
                'http' => 'vanilla',
                'persistence' => $config['persistence'],
                'auth' => ['bearer'],
                'registration' => 'closed',
            ]);

            return;
        }

        // Tout le reste de /api exige une identité : elle est établie AVANT le routage, pour que
        // la réponse sans jeton soit 401 quelle que soit la route (existante ou non).
        $user = $this->authenticate($r);
        $accountId = $user->id();

        if (!self::servie($m, $p)) {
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
            return new FixedCurrentUser(null);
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

    /** `limit` absent, ou entier de 1 à ListTodos::MAX_LIMIT écrit en chiffres (contrat). */
    private static function limitConforme(?string $valeur): bool
    {
        return $valeur === null
            || (preg_match('/^\d{1,9}$/', $valeur) === 1 && (int) $valeur >= 1 && (int) $valeur <= ListTodos::MAX_LIMIT);
    }

    /** L'opération (méthode, chemin reçu) est-elle dans OPERATIONS ? Un paramètre de chemin vaut un segment. */
    public static function servie(string $methode, string $chemin): bool
    {
        foreach (self::OPERATIONS as [$verbe, $gabarit]) {
            $motif = '#^' . preg_replace('#\\\{[^/]+\\\}#', '[^/]+', preg_quote($gabarit, '#')) . '$#';
            if (strtolower($methode) === $verbe && preg_match($motif, $chemin) === 1) {
                return true;
            }
        }

        return false;
    }

    /** Les opérations servies, en fragment OpenAPI (chemins, verbes, sécurité effective). */
    public static function openapiServi(): array
    {
        $paths = [];
        foreach (self::OPERATIONS as [$verbe, $gabarit, $schema]) {
            $paths[$gabarit][$verbe] = ['security' => $schema === null ? [] : [[$schema => []]]];
        }

        return ['openapi' => '3.1.0', 'paths' => $paths];
    }
}
