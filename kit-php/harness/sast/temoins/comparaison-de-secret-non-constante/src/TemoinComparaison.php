<?php

function verifier(string $secret, string $tokenHash, string $recu, ?string $password): bool
{
    if ($password === null || $password === '') {
        return false;
    }
    if ($secret === $recu) { // SAST-ROUGE
        return true;
    }
    if ($tokenHash == $recu) { // SAST-ROUGE
        return true;
    }

    return hash_equals($secret, $recu);
}
