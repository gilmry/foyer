<?php

declare(strict_types=1);

/**
 * Routeur de la cible jetable (harness/cible-jetable.sh) : celui du harnais (dev-router.php), plus
 * une ligne de journal par réponse, au format d'accès habituel (« [cible] "GET /chemin HTTP/1.1"
 * 200 »), écrite APRÈS la réponse (erreur fatale comprise). Le serveur intégré de PHP ne journalise
 * pas le code des requêtes passées au contrôleur frontal ; le gate `dast` compte les 5xx dans ces
 * lignes, par harness/dast_verdict.py (le même que kit-fastapi, qui lit ce format).
 */
register_shutdown_function(static function (): void {
    $code = http_response_code();
    file_put_contents('php://stderr', sprintf(
        "[cible] \"%s %s HTTP/1.1\" %03d\n",
        preg_replace('/[^A-Z]/', '', (string) ($_SERVER['REQUEST_METHOD'] ?? '?')),
        preg_replace('/[^\x21-\x7e]|"/', '?', (string) parse_url((string) ($_SERVER['REQUEST_URI'] ?? '/'), PHP_URL_PATH)),
        is_int($code) ? $code : 0,
    ));
});

return require __DIR__ . '/dev-router.php';
