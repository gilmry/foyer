#!/usr/bin/env bash
# Le gate `mutants` est lui-même testé : un gate qui peut passer au vert à tort ne prouve rien.
# Sept cas sur un mini-dépôt PHP jetable : tué (0), survivant non déclaré (1), survivant déclaré (0),
# survivant déclaré mais tué (1), orphelin (2), sélection vide (3), catalogue mal formé (4) ; et un
# mutant qui ne se charge plus (erreur fatale de PHP) : invalide (3), jamais compté comme tué.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_php_image
IMAGE="${MUTANTS_IMAGE:-todo-kit-php:local}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/src" "$T/tests/mutants" "$T/harness"
cp "$ROOT/harness/.phpunit.phar" "$T/harness/"
cat > "$T/harness/phpunit.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<phpunit bootstrap="../src/Regle.php" failOnWarning="true" failOnRisky="true">
    <testsuites><testsuite name="t"><directory>../tests</directory></testsuite></testsuites>
</phpunit>
XML
cat > "$T/src/Regle.php" <<'PHP'
<?php
function accepte(int $age): bool
{
    if ($age < 18) {
        return false;
    }
    return true;
}

function libelle(string $nom): string
{
    return trim($nom);
}
PHP
cat > "$T/tests/RegleTest.php" <<'PHP'
<?php
use PHPUnit\Framework\TestCase;

final class RegleTest extends TestCase
{
    public function testMineurRefuse(): void { self::assertFalse(accepte(17)); }
    public function testMajeurAccepte(): void { self::assertTrue(accepte(30)); }
    public function testLibelleExiste(): void { self::assertIsString(libelle(' a ')); }
}
PHP
echate=0
cas() { # nom, code attendu, contenu du catalogue
  printf '%s\n' "$3" > "$T/tests/mutants/catalogue.toml"
  python3 -I "$ROOT/harness/mutants.py" --racine "$T" --image "$IMAGE" --rapport rapports-mutants >/dev/null 2>&1
  local c=$?
  if [ "$c" -eq "$2" ]; then echo "  ✓ $1 (code $c)"; else echo "  ✗ $1 : code $c, attendu $2"; echate=1; fi
}
M='[[mutant]]
id = "M-R-age-1"
protege = "R-age"
fichier = "src/Regle.php"'
cas "tué" 0 "$M
avant = \"if (\$age < 18) {\"
apres = \"if (\$age < 17) {\"
tests = [\"tests/RegleTest.php\"]"
cas "survivant non déclaré" 1 "$M
avant = \"return trim(\$nom);\"
apres = \"return \$nom;\"
tests = [\"tests/RegleTest.php\"]"
cas "survivant déclaré" 0 "$M
avant = \"return trim(\$nom);\"
apres = \"return \$nom;\"
tests = [\"tests/RegleTest.php\"]
attendu = \"survivant\"
story = \"TE-1\""
cas "survivant déclaré mais tué" 1 "$M
avant = \"if (\$age < 18) {\"
apres = \"if (\$age < 17) {\"
tests = [\"tests/RegleTest.php\"]
attendu = \"survivant\"
story = \"TE-1\""
cas "orphelin" 2 "$M
avant = \"if (\$age <= 18) {\"
apres = \"if (\$age < 17) {\"
tests = [\"tests/RegleTest.php\"]"
cas "sélection vide" 3 "$M
avant = \"if (\$age < 18) {\"
apres = \"if (\$age < 17) {\"
tests = [\"tests/AbsentTest.php\"]"
cas "catalogue mal formé" 4 "$M
avant = \"if (\$age < 18) {\"
apres = \"if (\$age < 17) {\""
cas "mutant qui ne se charge plus (erreur fatale)" 3 "$M
avant = \"return true;\"
apres = \"return true\"
tests = [\"tests/RegleTest.php\"]"
[ "$echate" -eq 0 ] && echo "mutants-autotest : 🟢" || echo "mutants-autotest : 🔴"
exit "$echate"
