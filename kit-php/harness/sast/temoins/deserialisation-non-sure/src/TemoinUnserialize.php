<?php

function lire(string $brut): mixed
{
    $a = unserialize($brut); // SAST-ROUGE
    $b = unserialize($brut, ['allowed_classes' => false]);

    return json_decode($brut, true, 16, JSON_THROW_ON_ERROR) ?? [$a, $b];
}
