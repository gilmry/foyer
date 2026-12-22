<?php

function servir(): void
{
    $page = $_GET['page'];
    include $page; // SAST-ROUGE
    echo $_POST['nom']; // SAST-ROUGE
    readfile($_GET['f']); // SAST-ROUGE
    echo htmlspecialchars($_GET['q']);
    echo (int) $_GET['n'];
}
