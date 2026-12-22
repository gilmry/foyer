<?php

declare(strict_types=1);

namespace TodoApp\Http\ApiPlatform\Security;

use Psr\Container\ContainerInterface;
use Symfony\Component\EventDispatcher\EventSubscriberInterface;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpKernel\Event\RequestEvent;
use Symfony\Component\HttpKernel\KernelEvents;
use Symfony\Component\Security\Http\Event\LogoutEvent;
use TodoApp\Domain\Identity\IdentiteDeleguee;
use TodoApp\Http\ApiPlatform\ProblemSubscriber;

/**
 * Mode d'identité de l'instance (ADR-005), tenu AVANT le pare-feu :
 *  - `oidc` : la connexion par mot de passe, l'inscription et les routes du second facteur du kit
 *    sont fermées (403) : le compte naît et s'authentifie chez le fournisseur, son second facteur
 *    fait foi ; à la déconnexion, l'adresse de fin de session chez le fournisseur ;
 *  - `interne` : les routes de la connexion déléguée n'existent pas (404).
 */
final class IdentiteGuard implements EventSubscriberInterface
{
    private const FERMEES_EN_OIDC = '#^/api/(login|register|auth/second-factor(/.*)?)$#';
    private const DELEGUEES = '#^/api/auth/oidc/#';

    public function __construct(private readonly string $identite, private readonly ContainerInterface $ports)
    {
    }

    public static function getSubscribedEvents(): array
    {
        return [
            // Avant le pare-feu (priorité 8) et avec l'OriginGuard (16).
            KernelEvents::REQUEST => ['onRequest', 17],
            // Après l'OriginGuard, qui pose le 204 de l'identité interne.
            LogoutEvent::class => ['onLogout', -8],
        ];
    }

    public function onRequest(RequestEvent $event): void
    {
        if (!$event->isMainRequest()) {
            return;
        }
        $chemin = $event->getRequest()->getPathInfo();
        if ($this->identite === 'oidc' && preg_match(self::FERMEES_EN_OIDC, $chemin) === 1) {
            $event->setResponse(ProblemSubscriber::response(403, 'Identité déléguée : connexion par le fournisseur d\'identité seulement.'));
        } elseif ($this->identite !== 'oidc' && preg_match(self::DELEGUEES, $chemin) === 1) {
            $event->setResponse(ProblemSubscriber::response(404));
        }
    }

    public function onLogout(LogoutEvent $event): void
    {
        if ($this->identite !== 'oidc') {
            return;
        }
        /** @var IdentiteDeleguee $oidc */
        $oidc = $this->ports->get(IdentiteDeleguee::class);
        $event->setResponse(new JsonResponse(['endSessionUrl' => $oidc->adresseDeFinDeSession()]));
    }
}
