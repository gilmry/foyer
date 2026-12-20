<?php

declare(strict_types=1);

namespace TodoApp\Domain\Protection;

/** Chiffré altéré, mauvaise clé ou mauvais contexte (champ copié ailleurs) : erreur interne (500). */
final class ChiffrementIntegriteException extends \RuntimeException
{
}
