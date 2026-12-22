<?php

declare(strict_types=1);

namespace TodoApp\Domain\Identity;

/**
 * Port de l'authentification déléguée (TODO_IDENTITE=oidc, ADR-005 du kit) : flux « code
 * d'autorisation » avec PKCE, mené par le serveur.
 */
interface IdentiteDeleguee
{
    /**
     * Enregistre une demande (état, vérificateur PKCE, nonce ; dix minutes, usage unique) et rend
     * l'adresse du fournisseur vers laquelle envoyer le navigateur.
     *
     * @throws FournisseurIndisponibleException
     */
    public function commencer(): string;

    /**
     * Consomme la demande désignée par l'état, échange le code, vérifie le jeton d'identité.
     *
     * @throws IdentiteDelegueeRefuseeException
     * @throws FournisseurIndisponibleException
     */
    public function terminer(string $code, string $etat): ExternalIdentity;

    /** Adresse de fin de session chez le fournisseur, ou null s'il n'en annonce pas (ou est injoignable). */
    public function adresseDeFinDeSession(): ?string;
}
