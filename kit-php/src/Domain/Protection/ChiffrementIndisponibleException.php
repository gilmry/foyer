<?php

declare(strict_types=1);

namespace TodoApp\Domain\Protection;

/**
 * Le service de clés ne répond pas, ou refuse l'application (accès coupé, coffre scellé) : on
 * refuse la requête (503), on ne sert JAMAIS de valeur en clair à la place.
 */
final class ChiffrementIndisponibleException extends \RuntimeException
{
}
