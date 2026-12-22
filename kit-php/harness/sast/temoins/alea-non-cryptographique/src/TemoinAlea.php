<?php

function tirages(): array
{
    return [
        rand(), // SAST-ROUGE
        mt_rand(1, 6), // SAST-ROUGE
        uniqid(), // SAST-ROUGE
        random_int(1, 6),
        bin2hex(random_bytes(16)),
    ];
}
