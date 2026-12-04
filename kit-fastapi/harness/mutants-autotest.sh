#!/usr/bin/env bash
# Le gate `mutants` est lui-même testé : un gate qui peut passer au vert à tort ne prouve rien.
# Six cas sur un mini-dépôt jetable : tué (0), survivant non déclaré (1), survivant déclaré (0),
# survivant déclaré mais tué (1), orphelin (2), sélection vide (3), catalogue mal formé (4).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_py_image
IMAGE="${MUTANTS_IMAGE:-todo-kit-fastapi:local}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/app" "$T/tests/mutants"
cat > "$T/app/regle.py" <<'PY'
def accepte(age: int) -> bool:
    if age < 18:
        return False
    return True


def libelle(nom: str) -> str:
    return nom.strip()
PY
cat > "$T/tests/test_regle.py" <<'PY'
from app.regle import accepte, libelle


def test_mineur_refuse():
    assert accepte(17) is False


def test_majeur_accepte():
    assert accepte(30) is True


def test_libelle_existe():
    assert isinstance(libelle(" a "), str)
PY
: > "$T/app/__init__.py"; : > "$T/tests/__init__.py"
echate=0
cas() { # nom, code attendu, contenu du catalogue
  printf '%s\n' "$3" > "$T/tests/mutants/catalogue.toml"
  python3 "$ROOT/harness/mutants.py" --racine "$T" --image "$IMAGE" --rapport rapports-mutants >/dev/null 2>&1
  local c=$?
  if [ "$c" -eq "$2" ]; then echo "  ✓ $1 (code $c)"; else echo "  ✗ $1 : code $c, attendu $2"; echate=1; fi
}
M='[[mutant]]
id = "M-R-age-1"
protege = "R-age"
fichier = "app/regle.py"'
cas "tué" 0 "$M
avant = \"if age < 18:\"
apres = \"if age < 17:\"
tests = [\"tests/test_regle.py\"]"
cas "survivant non déclaré" 1 "$M
avant = \"return nom.strip()\"
apres = \"return nom\"
tests = [\"tests/test_regle.py\"]"
cas "survivant déclaré" 0 "$M
avant = \"return nom.strip()\"
apres = \"return nom\"
tests = [\"tests/test_regle.py\"]
attendu = \"survivant\"
story = \"TE-1\""
cas "survivant déclaré mais tué" 1 "$M
avant = \"if age < 18:\"
apres = \"if age < 17:\"
tests = [\"tests/test_regle.py\"]
attendu = \"survivant\"
story = \"TE-1\""
cas "orphelin" 2 "$M
avant = \"if age <= 18:\"
apres = \"if age < 17:\"
tests = [\"tests/test_regle.py\"]"
cas "sélection vide" 3 "$M
avant = \"if age < 18:\"
apres = \"if age < 17:\"
tests = [\"tests/test_absent.py\"]"
cas "catalogue mal formé" 4 "$M
avant = \"if age < 18:\"
apres = \"if age < 17:\""
[ "$echate" -eq 0 ] && echo "mutants-autotest : 🟢" || echo "mutants-autotest : 🔴"
exit "$echate"
