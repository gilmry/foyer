<?php

function lancer(string $expression, string $commande): void
{
    eval($expression); // SAST-ROUGE
    system($commande); // SAST-ROUGE
    shell_exec($commande); // SAST-ROUGE
    proc_open($commande, [], $tubes); // SAST-ROUGE
    escapeshellarg($commande);
}
