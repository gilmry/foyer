<?php

declare(strict_types=1);

namespace TodoApp\Http\ApiPlatform;

use Symfony\Bundle\SecurityBundle\Security;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Exception\AccessDeniedHttpException;
use Symfony\Component\HttpKernel\Exception\BadRequestHttpException;
use Symfony\Component\HttpKernel\Exception\ConflictHttpException;
use Symfony\Component\HttpKernel\Exception\UnprocessableEntityHttpException;
use Symfony\Component\HttpKernel\Exception\TooManyRequestsHttpException;
use TodoApp\Adapter\Services;
use TodoApp\Application\Account\IssueAccessToken;
use TodoApp\Application\Account\RegisterAccount;
use TodoApp\Application\Account\RevokeAccessToken;
use TodoApp\Application\Identity\ConnecterIdentiteDeleguee;
use TodoApp\Application\Protection\EffacerPersonne;
use TodoApp\Domain\Account\AuthenticationRequiredException;
use TodoApp\Domain\Account\EmailAlreadyUsedException;
use TodoApp\Domain\Account\SecondFactorConflictException;
use TodoApp\Domain\Account\SecondFactorException;
use TodoApp\Domain\Account\SecondFactorRules;
use TodoApp\Domain\Account\TooManyAttemptsException;
use TodoApp\Domain\Identity\FournisseurIndisponibleException;
use TodoApp\Domain\Identity\IdentiteDeleguee;
use TodoApp\Domain\Identity\IdentiteDelegueeRefuseeException;
use Symfony\Component\HttpFoundation\RedirectResponse;
use TodoApp\Http\ApiPlatform\Security\AccountUserProvider;
use TodoApp\Http\ApiPlatform\Security\AuthenticationResponder;
use TodoApp\Http\ApiPlatform\Security\SecurityUser;

/** Routes de compte hors ressource API Platform : sonde, identité, inscription, révocation. */
final class AccountController
{
    public function __construct(private readonly Services $services)
    {
    }

    /** Sonde de santé publique : dit aussi QUELLE combinaison d'adaptateurs répond, et quelle version. */
    public function health(): JsonResponse
    {
        $config = $this->services->config();
        $this->services->pdo()->query('SELECT 1');

        return new JsonResponse([
            'status' => 'ok',
            'version' => $config['version'],
            'http' => 'apiplatform',
            'persistence' => $config['persistence'],
            'auth' => ['session', 'bearer'],
            'registration' => $config['registration'],
            'secondFactor' => $config['identite'] === 'oidc' ? 'delegue' : $config['second_factor'],
        ]);
    }

    /** Mode d'identité (ADR-005) : l'îlot y choisit son écran de connexion. */
    public function authConfig(): JsonResponse
    {
        $config = $this->services->config();

        return new JsonResponse(['mode' => $config['identite'], 'registration' => $config['registration'] === 'open']);
    }

    /** Navigation : vers le fournisseur (303), ou 503 s'il est injoignable. Fermée en identité interne (IdentiteGuard). */
    public function oidcStart(IdentiteDeleguee $oidc): Response
    {
        try {
            return new RedirectResponse($oidc->commencer(), 303);
        } catch (FournisseurIndisponibleException | IdentiteDelegueeRefuseeException) {
            return ProblemSubscriber::response(503, 'Le service de connexion est indisponible.');
        }
    }

    /**
     * Retour du fournisseur : session ouverte (le même cookie que l'identité interne) et accueil, ou
     * accueil marqué `#connexion-refusee` / `#connexion-indisponible`, sans détail ni cookie.
     */
    public function oidcCallback(Request $request, Security $security, AccountUserProvider $users, IdentiteDeleguee $oidc, ConnecterIdentiteDeleguee $connecter): Response
    {
        $code = $request->query->get('code');
        $etat = $request->query->get('state');
        try {
            $identite = $oidc->terminer(is_string($code) ? $code : '', is_string($etat) ? $etat : '');
            $compte = $connecter->execute($identite);
        } catch (IdentiteDelegueeRefuseeException) {
            return new RedirectResponse('/#connexion-refusee', 303);
        } catch (FournisseurIndisponibleException) {
            return new RedirectResponse('/#connexion-indisponible', 303);
        }
        $request->attributes->set(AuthenticationResponder::LOGIN_COMPLET, true);
        $security->login($users->loadById($compte->id()), 'json_login', 'main');

        return new RedirectResponse('/', 303);
    }

    public function me(Security $security): JsonResponse
    {
        $user = $security->getUser();
        if (!$user instanceof SecurityUser) {
            throw new AuthenticationRequiredException();
        }

        return new JsonResponse(['id' => $user->id, 'email' => $user->email]);
    }

    public const PHRASE_EFFACEMENT = 'effacer mon compte';

    /**
     * Droit à l'effacement (ADR-002, point 5) : depuis la session du navigateur seulement, jamais
     * par jeton porteur (un jeton volé n'efface pas un compte), phrase de confirmation recopiée.
     * Les clés de la personne sont détruites d'abord ; puis tâches, compte (jetons et second
     * facteur suivent par la base) ; la session est fermée.
     */
    public function eraseAccount(Request $request, Security $security): JsonResponse
    {
        $user = $security->getUser();
        if (!$user instanceof SecurityUser) {
            throw new AuthenticationRequiredException();
        }
        if ($security->getFirewallConfig($request)?->getName() !== 'main') {
            throw new AccessDeniedHttpException('Effacement depuis la session seulement.');
        }
        $data = self::strictJson($request, ['confirmation']);
        if (($data['confirmation'] ?? null) !== self::PHRASE_EFFACEMENT) {
            throw new BadRequestHttpException('Phrase de confirmation absente.');
        }
        (new EffacerPersonne($this->services->accounts(), $this->services->todos(), $this->services->protecteur()))->execute($user->id);
        // La déconnexion invalide la session et retire son cookie (delete_cookies du pare-feu).
        $security->logout(false);

        return new JsonResponse(['erased' => true]);
    }

    public const REGISTER_LIMIT = 10;
    public const REGISTER_WINDOW = 600;

    /**
     * Inscription, si la configuration l'ouvre (`registration: open`). Fermée : 403.
     * La réponse est LA MÊME (202, même corps, même calcul de hachage) que le courriel ait déjà un
     * compte ou non : la route ne permet pas de sonder les comptes existants. Dix demandes par
     * adresse IP et par dix minutes.
     */
    public function register(Request $request, RegisterAccount $register): JsonResponse
    {
        if ($this->services->config()['registration'] !== 'open') {
            throw new AccessDeniedHttpException('Inscription fermée.');
        }
        $slot = $this->services->attempts()->reserve('inscription:' . $request->getClientIp(), self::REGISTER_LIMIT, self::REGISTER_WINDOW);
        if (!$slot['accepted']) {
            throw new TooManyRequestsHttpException(max(1, $slot['retryAfter'] - time()));
        }
        $data = self::strictJson($request, ['email', 'password']);
        try {
            $register->execute($data['email'] ?? null, $data['password'] ?? null);
        } catch (EmailAlreadyUsedException) {
            // Même réponse : le compte existant n'est ni modifié ni révélé.
        }

        return new JsonResponse(['status' => 'accepted'], 202);
    }

    /** Révoque le jeton porteur de la requête. Avec une session et sans jeton : rien à révoquer. */
    public function revokeToken(Request $request, RevokeAccessToken $revoke): Response
    {
        if (!preg_match('/^Bearer\s+(\S+)$/i', (string) $request->headers->get('Authorization'), $m)) {
            throw new BadRequestHttpException('Aucun jeton porteur.');
        }
        $revoke->execute($m[1]);

        return new Response('', 204);
    }

    /**
     * Jeton porteur (ADR-001 amendé, ADR-003 point 7) : seulement depuis la session du navigateur,
     * ouverte il y a moins de cinq minutes (second facteur compris). Jamais sur le seul mot de
     * passe, jamais depuis un autre jeton porteur.
     */
    public function issueToken(Request $request, Security $security, IssueAccessToken $issue): JsonResponse
    {
        $user = $security->getUser();
        if (!$user instanceof SecurityUser || $security->getFirewallConfig($request)?->getName() !== 'main') {
            throw new AuthenticationRequiredException();
        }
        $depuis = $request->getSession()->get(AuthenticationResponder::AUTH_AT);
        if (!is_int($depuis) || time() - $depuis > SecondFactorRules::SESSION_RECENTE) {
            throw new AuthenticationRequiredException();
        }
        $issued = $issue->execute($user->id);

        return new JsonResponse(['token' => $issued['token'], 'expiresAt' => $issued['expiresAt']->format(DATE_ATOM)], 201);
    }

    /** Second temps de la connexion : code TOTP ou code de récupération ; consomme la session partielle. */
    public function verifySecondFactor(Request $request, Security $security, AccountUserProvider $users): Response
    {
        $jeton = $request->cookies->get(AuthenticationResponder::PREAUTH_COOKIE);
        $pre = $this->services->secondFactor()->preauth(is_string($jeton) ? $jeton : null);
        if ($pre === null || $pre['etape'] !== SecondFactorRules::MFA) {
            throw new AuthenticationRequiredException();
        }
        $code = self::code($request);
        $this->secondFactor(fn () => $this->services->secondFactor()->verifier($pre['accountId'], $code));
        if (!$this->services->secondFactor()->consommerPreauth((string) $jeton)) {
            throw new AuthenticationRequiredException();
        }

        return $this->ouvrirSession($request, $security, $users, $pre['accountId']);
    }

    /** Tire un secret TOTP (montré une fois) ; depuis une session partielle d'enrôlement, ou la session. */
    public function startSecondFactorEnrolment(Request $request, Security $security): JsonResponse
    {
        [$accountId] = $this->enrolable($request, $security);

        return new JsonResponse($this->secondFactor(fn () => $this->services->secondFactor()->demarrerEnrolement($accountId)));
    }

    /** Active le facteur sur son premier code juste, remet dix codes de récupération (une fois). */
    public function confirmSecondFactorEnrolment(Request $request, Security $security, AccountUserProvider $users): Response
    {
        [$accountId, $jeton] = $this->enrolable($request, $security);
        $code = self::code($request);
        $codes = $this->secondFactor(fn () => $this->services->secondFactor()->confirmerEnrolement($accountId, $code));
        if ($jeton !== null) {
            if (!$this->services->secondFactor()->consommerPreauth($jeton)) {
                throw new AuthenticationRequiredException();
            }
            $this->ouvrirSession($request, $security, $users, $accountId);
        }
        $reponse = new JsonResponse(['recoveryCodes' => $codes]);
        $reponse->headers->setCookie(AuthenticationResponder::preauthCookie($request, '', 0));

        return $reponse;
    }

    /** @return array{0:string,1:?string} le compte, et le jeton de la session partielle s'il y en a une */
    private function enrolable(Request $request, Security $security): array
    {
        $jeton = $request->cookies->get(AuthenticationResponder::PREAUTH_COOKIE);
        $pre = $this->services->secondFactor()->preauth(is_string($jeton) ? $jeton : null);
        if ($pre !== null && $pre['etape'] === SecondFactorRules::ENROLEMENT) {
            return [$pre['accountId'], (string) $jeton];
        }
        $user = $security->getUser();
        if ($user instanceof SecurityUser && $security->getFirewallConfig($request)?->getName() === 'main') {
            return [$user->id, null];
        }
        throw new AuthenticationRequiredException();
    }

    private function ouvrirSession(Request $request, Security $security, AccountUserProvider $users, string $accountId): Response
    {
        $account = $this->services->accounts()->findById($accountId) ?? throw new AuthenticationRequiredException();
        $request->attributes->set(AuthenticationResponder::LOGIN_COMPLET, true);
        $security->login($users->loadUserByIdentifier($account->email()), 'json_login', 'main');
        $reponse = new JsonResponse(['id' => $account->id(), 'email' => $account->email()]);
        $reponse->headers->setCookie(AuthenticationResponder::preauthCookie($request, '', 0));

        return $reponse;
    }

    /**
     * @template T
     * @param callable():T $geste
     * @return T
     */
    private function secondFactor(callable $geste): mixed
    {
        try {
            return $geste();
        } catch (TooManyAttemptsException $e) {
            throw new TooManyRequestsHttpException($e->retryAfter, 'Trop d\'essais.');
        } catch (SecondFactorConflictException) {
            throw new ConflictHttpException('Conflit.');
        } catch (SecondFactorException) {
            throw new AuthenticationRequiredException();
        }
    }

    private static function code(Request $request): string
    {
        $data = self::strictJson($request, ['code']);
        $code = $data['code'] ?? null;
        if (!is_string($code) || $code === '' || strlen($code) > 32) {
            throw new UnprocessableEntityHttpException('Code attendu.');
        }

        return $code;
    }

    /** Atteint seulement quand la requête de connexion n'a pas la forme JSON attendue. */
    public function malformedLogin(): Response
    {
        throw new BadRequestHttpException('Corps JSON attendu.');
    }

    /**
     * @param list<string> $allowed
     * @return array<string,mixed>
     */
    private static function strictJson(Request $request, array $allowed): array
    {
        $data = json_decode($request->getContent(), true);
        if (!is_array($data) || ($data !== [] && array_is_list($data)) || array_diff(array_keys($data), $allowed) !== []) {
            throw new BadRequestHttpException('Corps de requête invalide ou champ inconnu.');
        }

        return $data;
    }
}
