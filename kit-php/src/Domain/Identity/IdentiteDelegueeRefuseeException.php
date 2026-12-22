<?php

declare(strict_types=1);

namespace TodoApp\Domain\Identity;

use RuntimeException;

/** Demande inconnue, échue ou rejouée, refus du fournisseur, ou jeton d'identité qui ne passe pas la vérification. */
final class IdentiteDelegueeRefuseeException extends RuntimeException
{
}
