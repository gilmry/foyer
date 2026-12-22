<?php

declare(strict_types=1);

namespace TodoApp\Http\ApiPlatform;

use TodoApp\Http\ApiPlatform\Security\AuthenticationResponder;

use ApiPlatform\OpenApi\Factory\OpenApiFactoryInterface;
use ApiPlatform\OpenApi\Model\Operation;
use ApiPlatform\OpenApi\Model\PathItem;
use ApiPlatform\OpenApi\Model\RequestBody;
use ApiPlatform\OpenApi\Model\SecurityScheme;
use ApiPlatform\OpenApi\OpenApi;

/**
 * Complète la documentation OpenAPI produite par API Platform : les deux schémas de sécurité
 * (cookie de session, jeton porteur), leur exigence sur chaque opération, et les routes de compte
 * qui ne sont pas des ressources. Le contrat de référence reste openapi/todos.openapi.json ; le
 * gate e2e vérifie que cette documentation couvre chacune de ses opérations.
 */
final class OpenApiFactory implements OpenApiFactoryInterface
{
    private const SECURED = [['sessionCookie' => []], ['bearerToken' => []]];

    public function __construct(private readonly OpenApiFactoryInterface $inner)
    {
    }

    public function __invoke(array $context = []): OpenApi
    {
        $openApi = ($this->inner)($context);

        $schemes = $openApi->getComponents()->getSecuritySchemes() ?? new \ArrayObject();
        $schemes['sessionCookie'] = new SecurityScheme(type: 'apiKey', description: 'Session ouverte par POST /api/login.', name: Kernel::SESSION_COOKIE, in: 'cookie');
        $schemes['bearerToken'] = new SecurityScheme(type: 'http', description: 'Jeton opaque émis par POST /api/tokens, depuis une session récente.', scheme: 'bearer');
        $schemes['preauthCookie'] = new SecurityScheme(type: 'apiKey', description: 'Session partielle du second facteur (dix minutes), posée par POST /api/login ; n\'ouvre que les routes du second facteur.', name: AuthenticationResponder::PREAUTH_COOKIE, in: 'cookie');
        $openApi = $openApi->withComponents($openApi->getComponents()->withSecuritySchemes($schemes));

        $paths = $openApi->getPaths();
        foreach ($paths->getPaths() as $path => $item) {
            foreach (['Get', 'Post', 'Patch', 'Put', 'Delete'] as $method) {
                $operation = $item->{'get' . $method}();
                if ($operation instanceof Operation) {
                    $item = $item->{'with' . $method}($operation->withSecurity(self::SECURED));
                }
            }
            $paths->addPath($path, $item);
        }

        $credentials = new RequestBody(content: new \ArrayObject(['application/json' => ['schema' => [
            'type' => 'object', 'required' => ['email', 'password'], 'additionalProperties' => false,
            'properties' => ['email' => ['type' => 'string', 'format' => 'email'], 'password' => ['type' => 'string', 'format' => 'password']],
        ]]]), required: true);
        $public = static fn (string $id, string $summary, array $responses, ?RequestBody $body = null): Operation
            => new Operation(operationId: $id, tags: ['Compte'], responses: $responses, summary: $summary, requestBody: $body, security: []);
        $secured = static fn (string $id, string $summary, array $responses, array $security = self::SECURED): Operation
            => new Operation(operationId: $id, tags: ['Compte'], responses: $responses, summary: $summary, security: $security);

        $code = new RequestBody(content: new \ArrayObject(['application/json' => ['schema' => [
            'type' => 'object', 'required' => ['code'], 'additionalProperties' => false, 'properties' => ['code' => ['type' => 'string']],
        ]]]), required: true);
        $preauth = [['preauthCookie' => []]];
        $enrolement = [['preauthCookie' => []], ['sessionCookie' => []]];
        $paths->addPath('/api/login', new PathItem(post: $public('login', 'Premier temps de la connexion : session, ou session partielle du second facteur', ['200' => ['description' => 'Étape suivante (complete, mfa ou enrolement)'], '401' => ['description' => 'Identifiants refusés'], '429' => ['description' => 'Trop de tentatives']], $credentials)));
        $paths->addPath('/api/auth/second-factor/verify', new PathItem(post: $secured('verifySecondFactor', 'Second temps de la connexion', ['200' => ['description' => 'Session ouverte'], '401' => ['description' => 'Code refusé'], '422' => ['description' => 'Code attendu'], '429' => ['description' => 'Trop d\'essais']], $preauth)->withRequestBody($code)));
        $paths->addPath('/api/auth/second-factor/enrolment', new PathItem(post: $secured('startSecondFactorEnrolment', 'Tire un secret TOTP', ['200' => ['description' => 'Secret, montré une fois'], '401' => ['description' => 'Authentification requise'], '409' => ['description' => 'Facteur déjà actif']], $enrolement)));
        $paths->addPath('/api/auth/second-factor/enrolment/confirm', new PathItem(post: $secured('confirmSecondFactorEnrolment', 'Active le facteur, remet les codes de récupération', ['200' => ['description' => 'Codes de récupération, montrés une fois'], '401' => ['description' => 'Code refusé'], '409' => ['description' => 'Aucun enrôlement en attente'], '422' => ['description' => 'Code attendu'], '429' => ['description' => 'Trop d\'essais']], $enrolement)->withRequestBody($code)));
        $paths->addPath('/api/logout', new PathItem(post: $secured('logout', 'Ferme la session', ['200' => ['description' => 'Identité déléguée : adresse de fin de session chez le fournisseur'], '204' => ['description' => 'Session fermée']], [['sessionCookie' => []]])));
        // Identité déléguée (ADR-005) : configuration, puis deux NAVIGATIONS (redirections 303).
        $paths->addPath('/api/auth/config', new PathItem(get: $public('authConfig', 'Mode d\'identité de l\'instance', ['200' => ['description' => 'Mode d\'identité']])));
        $paths->addPath('/api/auth/oidc/start', new PathItem(get: $public('oidcStart', 'Commence une connexion déléguée', ['303' => ['description' => 'Vers le fournisseur d\'identité'], '404' => ['description' => 'Identité interne'], '503' => ['description' => 'Fournisseur injoignable']])));
        $paths->addPath('/api/auth/oidc/callback', new PathItem(get: $public('oidcCallback', 'Retour du fournisseur d\'identité', ['303' => ['description' => 'Vers l\'accueil'], '404' => ['description' => 'Identité interne']])));
        $paths->addPath('/api/register', new PathItem(post: $public('register', 'Crée un compte (si l\'inscription est ouverte)', ['202' => ['description' => 'Demande acceptée (même réponse que le courriel ait déjà un compte ou non)'], '403' => ['description' => 'Inscription fermée'], '422' => ['description' => 'Validation refusée'], '429' => ['description' => 'Trop de demandes']], $credentials)));
        $paths->addPath('/api/tokens', new PathItem(post: $secured('issueToken', 'Émet un jeton porteur, depuis une session récente', ['201' => ['description' => 'Jeton émis'], '401' => ['description' => 'Session absente ou trop ancienne']], [['sessionCookie' => []]])));
        $paths->addPath('/api/tokens/current', new PathItem(delete: $secured('revokeToken', 'Révoque le jeton porteur courant', ['204' => ['description' => 'Jeton révoqué']], [['bearerToken' => []]])));
        $confirmation = new RequestBody(content: new \ArrayObject(['application/json' => ['schema' => [
            'type' => 'object', 'required' => ['confirmation'], 'additionalProperties' => false,
            'properties' => ['confirmation' => ['type' => 'string', 'maxLength' => 64]],
        ]]]), required: true);
        $paths->addPath('/api/me', new PathItem(
            get: $secured('me', 'Compte courant', ['200' => ['description' => 'Compte courant'], '401' => ['description' => 'Authentification requise']]),
            delete: $secured('eraseAccount', 'Efface le compte de l\'appelant (depuis la session, phrase de confirmation)', ['200' => ['description' => 'Compte effacé'], '400' => ['description' => 'Phrase de confirmation absente'], '401' => ['description' => 'Authentification requise'], '403' => ['description' => 'Demandé par jeton porteur, ou origine refusée'], '503' => ['description' => 'Service de clés indisponible']], [['sessionCookie' => []]])->withRequestBody($confirmation),
        ));
        $paths->addPath('/api/health', new PathItem(get: $public('health', 'Sonde de santé', ['200' => ['description' => 'Service et base joignables'], '503' => ['description' => 'Service indisponible']])));

        return $openApi;
    }
}
