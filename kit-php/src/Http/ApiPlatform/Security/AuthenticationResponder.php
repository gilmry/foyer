<?php

declare(strict_types=1);

namespace TodoApp\Http\ApiPlatform\Security;

use Symfony\Component\HttpFoundation\Cookie;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Security\Core\Authentication\Token\Storage\TokenStorageInterface;
use Symfony\Component\Security\Core\Authentication\Token\TokenInterface;
use Symfony\Component\Security\Core\Exception\AccessDeniedException;
use Symfony\Component\Security\Core\Exception\AuthenticationException;
use Symfony\Component\Security\Core\Exception\TooManyLoginAttemptsAuthenticationException;
use Symfony\Component\Security\Http\Authentication\AuthenticationFailureHandlerInterface;
use Symfony\Component\Security\Http\Authentication\AuthenticationSuccessHandlerInterface;
use Symfony\Component\Security\Http\Authorization\AccessDeniedHandlerInterface;
use Symfony\Component\Security\Http\EntryPoint\AuthenticationEntryPointInterface;
use TodoApp\Application\Account\SecondFactorService;
use TodoApp\Domain\Account\AccountRepository;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Http\ApiPlatform\ProblemSubscriber;

/**
 * Toutes les réponses d'authentification, en JSON :
 *  - mot de passe juste → 200 et `{id, email, step}` (ADR-003) : `complete` ouvre la session ;
 *    `mfa` ou `enrolement` n'ouvrent qu'une session PARTIELLE (cookie `kit_preauth`, dix minutes,
 *    cantonné aux routes du second facteur) et la session du navigateur n'est pas authentifiée ;
 *  - échec → 401, LE MÊME corps que le compte soit inconnu ou le mot de passe faux ;
 *  - trop d'essais → 429 et l'attente (`Retry-After`) ;
 *  - accès sans identité → 401 ; identité sans droit → 403.
 */
final class AuthenticationResponder implements AuthenticationSuccessHandlerInterface, AuthenticationFailureHandlerInterface, AuthenticationEntryPointInterface, AccessDeniedHandlerInterface
{
    public const PREAUTH_COOKIE = 'kit_preauth';
    public const PREAUTH_PATH = '/api/auth/second-factor';
    /** Attribut de requête : le second facteur vient d'être passé (connexion par le contrôleur). */
    public const LOGIN_COMPLET = '_kit_login_complet';
    /** Attribut de session : heure de la connexion complète (jeton porteur, ADR-003 point 7). */
    public const AUTH_AT = '_kit_auth_at';

    public function __construct(
        private readonly AccountRepository $accounts,
        private readonly SecondFactorService $secondFactor,
        private readonly TokenStorageInterface $tokenStorage,
    ) {
    }

    public function onAuthenticationSuccess(Request $request, TokenInterface $token): Response
    {
        $user = $token->getUser();
        if (!$user instanceof SecurityUser) {
            return new JsonResponse([], 200);
        }
        if ($request->attributes->get(self::LOGIN_COMPLET, false) === true) {
            $request->getSession()->set(self::AUTH_AT, time());

            return new JsonResponse(['id' => $user->id, 'email' => $user->email]);
        }
        $account = $this->accounts->findById($user->id);
        if ($account === null) {
            return self::unauthorized();
        }
        $suite = $this->secondFactor->apresMotDePasse($account);
        $corps = ['id' => $user->id, 'email' => $user->email, 'step' => $suite['etape']];
        if ($suite['preauth'] === null) {
            $request->getSession()->set(self::AUTH_AT, time());

            return new JsonResponse($corps);
        }
        // Mot de passe juste, second facteur à passer : la session n'est PAS ouverte, l'essai est
        // rendu sans effacer les échecs antérieurs (LoginLimiter::reset).
        $request->attributes->set(LoginLimiter::SECOND_FACTEUR_ATTENDU, true);
        $this->tokenStorage->setToken(null);
        $request->getSession()->invalidate();
        $reponse = new JsonResponse($corps);
        $reponse->headers->setCookie(self::preauthCookie($request, $suite['preauth'], SecondFactorRules::PREAUTH_TTL));

        return $reponse;
    }

    public static function preauthCookie(Request $request, string $valeur, int $ttl): Cookie
    {
        return Cookie::create(self::PREAUTH_COOKIE, $valeur, $ttl > 0 ? time() + $ttl : 1, self::PREAUTH_PATH, null, $request->isSecure(), true, false, Cookie::SAMESITE_STRICT);
    }

    public function onAuthenticationFailure(Request $request, AuthenticationException $exception): Response
    {
        if ($exception instanceof TooManyLoginAttemptsAuthenticationException) {
            $attente = (int) $request->attributes->get(LoginLimiter::ATTENTE, 60);

            return ProblemSubscriber::response(429, 'Trop d\'essais. Réessayez plus tard.', [], ['Retry-After' => (string) max(1, $attente)]);
        }

        return self::unauthorized();
    }

    public function start(Request $request, ?AuthenticationException $authException = null): Response
    {
        return self::unauthorized();
    }

    public function handle(Request $request, AccessDeniedException $accessDeniedException): Response
    {
        return ProblemSubscriber::response(403);
    }

    private static function unauthorized(): Response
    {
        return ProblemSubscriber::response(401, 'Authentification requise ou identifiants refusés.', [], ['WWW-Authenticate' => 'Bearer']);
    }
}
