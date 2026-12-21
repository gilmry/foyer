<?php

declare(strict_types=1);

namespace TodoApp\Http\ApiPlatform\Security;

use Symfony\Component\HttpFoundation\RateLimiter\PeekableRequestRateLimiterInterface;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\RateLimiter\RateLimit;
use Symfony\Component\Security\Http\SecurityRequestAttributes;
use TodoApp\Adapter\Services;
use TodoApp\Domain\Account\AccountRules;

/**
 * Limiteur des essais de connexion, branché sur `login_throttling` des DEUX pare-feu à mot de
 * passe (`main` et `token_issue`) : un seul compteur, quel que soit le point d'entrée.
 *
 * Il remplace le limiteur par défaut de Symfony, dont la clé est l'identifiant tel que saisi
 * (« a@x.fr », « a@x.fr » précédé d'une espace et « A@x.fr » avaient chacun leur compteur pour le
 * même compte), qui tient un compteur par pare-feu, et qui ne compte l'essai qu'APRÈS l'échec
 * (N requêtes simultanées passaient toutes). Ici :
 *  - la clé du compte est le courriel NORMALISÉ, celui-là même qui sert à chercher le compte ;
 *  - le plafond par compte ne dépend pas de l'adresse IP (5 essais par minute) ;
 *  - un plafond par adresse IP borne le nombre de comptes essayés (clé `login_ip_limit`) ;
 *  - l'essai est RÉSERVÉ, sous verrou de la base (table `attempt_windows`), AVANT la vérification
 *    du mot de passe.
 * Une connexion réussie remet le compteur du compte à zéro et rend l'essai à l'adresse.
 */
final class LoginLimiter implements PeekableRequestRateLimiterInterface
{
    public const ACCOUNT_LIMIT = 5;
    public const WINDOW = 60;
    /** Attribut de requête : mot de passe juste, second facteur à passer (l'essai est rendu, les échecs restent). */
    public const SECOND_FACTEUR_ATTENDU = '_kit_second_facteur_attendu';
    /** Attribut de requête : attente du verrouillage, en secondes (Retry-After). */
    public const ATTENTE = '_kit_attente';

    /** Attribut de requête : l'essai est déjà compté (par peek ou par consume), une seule fois. */
    private const RESERVE = '_kit_login_essai_compte';

    public function __construct(private readonly Services $services)
    {
    }

    /** Appelé par Symfony avant la vérification du mot de passe : c'est ici que l'essai est réservé. */
    /**
     * Pare-feu sans état : Symfony appelle peek() avant de vérifier le mot de passe, puis consume().
     * L'essai est compté ici, une fois.
     */
    public function peek(Request $request): RateLimit
    {
        $request->attributes->set(self::RESERVE, true);

        return $this->reserver($request);
    }

    /**
     * Pare-feu à session : depuis Symfony 7.4.24, le listener n'appelle plus peek() mais seulement
     * consume() (paramètre « stateless » de LoginThrottlingListener). L'essai est alors compté ici ;
     * sinon, peek() l'a déjà fait et consume() ne recompte pas.
     */
    public function consume(Request $request): RateLimit
    {
        if ($request->attributes->get(self::RESERVE, false)) {
            return new RateLimit(0, new \DateTimeImmutable('+' . self::WINDOW . ' seconds'), true, self::ACCOUNT_LIMIT + 1);
        }
        $request->attributes->set(self::RESERVE, true);

        return $this->reserver($request);
    }

    private function reserver(Request $request): RateLimit
    {
        $ipLimit = (int) $this->services->config()['login_ip_limit'];
        if ($ipLimit > 0) {
            $ip = $this->services->attempts()->reserve($this->ipKey($request), $ipLimit, self::WINDOW);
            if (!$ip['accepted']) {
                return $this->refused($ip['retryAfter']);
            }
        }
        // Verrouillage croissant par courriel (ADR-003, point 5), le même compteur que le second facteur.
        $account = $this->services->attempts()->reserveFailure($this->accountKey($request), time());
        if (!$account['accepted']) {
            if ($ipLimit > 0) {
                $this->services->attempts()->release($this->ipKey($request));
            }
            $request->attributes->set(self::ATTENTE, $account['retryAfter']);

            return $this->refused(time() + $account['retryAfter']);
        }

        // Symfony lit ce résultat comme un état « avant l'essai » : il refuse s'il reste 0 jeton et
        // n'appelle reset() au succès que si le compteur a été entamé. On lui rend donc ce qui
        // restait avant la réservation, sur une limite décalée de un, pour que reset() soit
        // toujours appelé au succès.
        return new RateLimit(self::ACCOUNT_LIMIT, new \DateTimeImmutable('+' . self::WINDOW . ' seconds'), true, self::ACCOUNT_LIMIT + 1);
    }

    /** Appelé après un échec : l'essai est déjà compté, il n'y a rien à ajouter. */
    /** Appelé après une connexion réussie. */
    public function reset(Request $request): void
    {
        $identifier = $request->attributes->get(SecurityRequestAttributes::LAST_USERNAME, '');
        if (!is_string($identifier) || trim($identifier) === '') {
            // Connexion ouverte par le contrôleur après le second facteur : il a déjà remis le compteur à zéro.
            return;
        }
        if ($request->attributes->get(self::SECOND_FACTEUR_ATTENDU, false) === true) {
            $this->services->attempts()->release($this->accountKey($request));
        } else {
            $this->services->attempts()->reset($this->accountKey($request));
        }
        if ((int) $this->services->config()['login_ip_limit'] > 0) {
            $this->services->attempts()->release($this->ipKey($request));
        }
    }

    private function refused(int $retryAfter): RateLimit
    {
        return new RateLimit(0, new \DateTimeImmutable('@' . max($retryAfter, time() + 1)), false, self::ACCOUNT_LIMIT + 1);
    }

    private function accountKey(Request $request): string
    {
        $identifier = $request->attributes->get(SecurityRequestAttributes::LAST_USERNAME, '');

        return 'compte:' . AccountRules::normalizeEmail(is_string($identifier) ? $identifier : '');
    }

    private function ipKey(Request $request): string
    {
        return 'adresse:' . (string) $request->getClientIp();
    }
}
