<?php

declare(strict_types=1);

/**
 * Gate `architecture` : le sens des dépendances entre couches (exit 0 = 🟢, ≠0 = 🔴).
 * PHP seul (tokenizer), sans Composer : il tourne partout où tourne PHP, en moins d'une seconde.
 * Complète le H1 de verify.php, qui ne regarde que les bibliothèques d'infrastructure.
 *
 *   A1  src/Domain/       ne dépend d'aucune autre couche (Application, Adapter, Http) ni des
 *                         classes d'infrastructure du paquet (TodoApp\Config, Database, Application)
 *   A2  src/Application/  ne dépend ni des adaptateurs, ni de HTTP, ni de ces classes
 *   A3  src/Adapter/      ne dépend pas de HTTP
 *   A4  src/Http/         ne dépend pas des adaptateurs : une route appelle un cas d'usage par un
 *                         port, la composition (choix des adaptateurs) vit hors de la couche HTTP
 *   A5  chaque cas d'usage (classe à méthode `execute` sous src/Application/) est nommé dans un
 *       test sous tests/
 *
 * Une dépendance = un `use` de l'espace TodoApp, ou un nom pleinement qualifié \TodoApp\… dans le
 * code. Cliquet : les écarts qui existaient quand la règle est née sont listés, avec leur motif,
 * dans harness/architecture-ecarts.txt. Tout écart absent de cette liste rend le gate rouge. Un
 * écart corrigé se retire de la liste ; on n'y ajoute jamais rien sans décision tracée (ADR du kit).
 * Limites nommées : un nom construit dans une chaîne (class_exists, ::class concaténé) n'est pas suivi.
 */
$root = dirname(__DIR__);
$ecarts = $root . '/harness/architecture-ecarts.txt';
$infra = ['TodoApp\\Config', 'TodoApp\\Database', 'TodoApp\\Application'];
$regles = [
    'A1' => ['Domain', ['TodoApp\\Application\\', 'TodoApp\\Adapter\\', 'TodoApp\\Http\\', ...$infra]],
    'A2' => ['Application', ['TodoApp\\Adapter\\', 'TodoApp\\Http\\', ...$infra]],
    'A3' => ['Adapter', ['TodoApp\\Http\\']],
    'A4' => ['Http', ['TodoApp\\Adapter\\']],
];

/** @return list<string> les noms de l'espace TodoApp dont dépend un fichier */
function dependances(string $fichier): array
{
    $jetons = token_get_all((string) file_get_contents($fichier));
    $noms = [];
    $n = count($jetons);
    for ($i = 0; $i < $n; $i++) {
        $t = $jetons[$i];
        if (!is_array($t)) {
            continue;
        }
        if ($t[0] === T_USE) {
            // use A\B; use A\B as C; use A\{B, C\D}; use function … : on lit jusqu'au « ; ».
            $texte = '';
            for ($j = $i + 1; $j < $n && $jetons[$j] !== ';'; $j++) {
                if ($jetons[$j] === '(') {
                    break;   // use (…) d'une fermeture : pas un import
                }
                $texte .= is_array($jetons[$j]) ? $jetons[$j][1] : $jetons[$j];
                if ($jetons[$j] === '}') {
                    break;
                }
            }
            $texte = preg_replace('/\s+/', '', $texte) ?? '';
            $texte = preg_replace('/^(function|const)(?=[A-Z\\\\])/', '', $texte) ?? $texte;
            if (preg_match('/^\\\\?([A-Za-z0-9_\\\\]+)\\\\\{(.*)\}$/', $texte, $m)) {
                foreach (explode(',', $m[2]) as $partie) {
                    $noms[] = $m[1] . '\\' . preg_replace('/as[A-Za-z0-9_]+$/', '', $partie);
                }
            } elseif ($texte !== '') {
                foreach (explode(',', $texte) as $partie) {
                    $noms[] = ltrim(preg_replace('/as[A-Za-z0-9_]+$/', '', $partie) ?? '', '\\');
                }
            }
            $i = $j;
        } elseif (defined('T_NAME_FULLY_QUALIFIED') && $t[0] === T_NAME_FULLY_QUALIFIED) {
            $noms[] = ltrim($t[1], '\\');
        }
    }
    $noms = array_values(array_unique(array_filter($noms, static fn (string $s): bool => str_starts_with($s, 'TodoApp\\'))));
    sort($noms);
    return $noms;
}

/** @return list<string> */
function fichiers(string $dossier): array
{
    if (!is_dir($dossier)) {
        return [];
    }
    $sortie = [];
    foreach (new RecursiveIteratorIterator(new RecursiveDirectoryIterator($dossier, FilesystemIterator::SKIP_DOTS)) as $f) {
        if ($f->isFile() && str_ends_with($f->getFilename(), '.php')) {
            $sortie[] = $f->getPathname();
        }
    }
    sort($sortie);
    return $sortie;
}

$constats = [];
foreach ($regles as $code => [$couche, $interdits]) {
    foreach (fichiers("$root/src/$couche") as $f) {
        foreach (dependances($f) as $nom) {
            foreach ($interdits as $i) {
                if (str_ends_with($i, '\\') ? str_starts_with($nom, $i) : $nom === $i) {
                    $constats[] = "$code " . substr($f, strlen($root) + 1) . " $nom";
                    break;
                }
            }
        }
    }
}

// A5 : un cas d'usage par classe à méthode execute ; son nom doit paraître dans un test.
$tests = implode("\n", array_map(static fn (string $f): string => (string) file_get_contents($f), fichiers("$root/tests")));
foreach (fichiers("$root/src/Application") as $f) {
    $code = (string) file_get_contents($f);
    if (preg_match('/\bclass\s+([A-Za-z0-9_]+)/', $code, $m) && preg_match('/public\s+function\s+execute\s*\(/', $code)) {
        if (!preg_match('/\b' . preg_quote($m[1], '/') . '\b/', $tests)) {
            $constats[] = 'A5 ' . substr($f, strlen($root) + 1) . ' ' . $m[1] . ' sans test';
        }
    }
}
$constats = array_values(array_unique($constats));
sort($constats);

$connus = [];
if (is_file($ecarts)) {
    foreach (file($ecarts, FILE_IGNORE_NEW_LINES) ?: [] as $ligne) {
        $ligne = trim(explode('#', $ligne, 2)[0]);
        if ($ligne !== '') {
            $connus[$ligne] = true;
        }
    }
}
$nouveaux = array_values(array_filter($constats, static fn (string $c): bool => !isset($connus[$c])));
foreach ($nouveaux as $c) {
    echo "  ✗ $c\n";
}
foreach (array_keys($connus) as $c) {
    if (!in_array($c, $constats, true)) {
        echo "  ↺ écart corrigé, à retirer de harness/architecture-ecarts.txt : $c\n";
    }
}
if ($nouveaux !== []) {
    echo "architecture: 🔴 dépendance contraire au sens des couches (règles en tête de harness/architecture.php).\n";
    exit(1);
}
echo 'architecture: 🟢 sens des dépendances respecté (' . count($constats) . " écart(s) hérité(s), listé(s)).\n";
exit(0);
