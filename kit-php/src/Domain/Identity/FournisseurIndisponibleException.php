<?php

declare(strict_types=1);

namespace TodoApp\Domain\Identity;

use RuntimeException;

/** Fournisseur d'identité injoignable (découverte, clés publiques ou échange du code). */
final class FournisseurIndisponibleException extends RuntimeException
{
}
