#!/usr/bin/env bash
# Gate `verify` / `plancher` — invariants structurels (exit 0 = 🟢, ≠0 = 🔴). Pur (grep/fichiers).
#   G1 secrets hors code · G2 migrations réversibles + SQL portable · G3 aucun compte par migration · H1 pureté hexagonale
#   (domaine/application sans infra) · C1 contrat OpenAPI présent · K1 socle du kit intact.
set -uo pipefail
# Jamais « … | grep -q » sous pipefail : grep -q s'arrête au premier résultat, l'amont reçoit
# SIGPIPE, le pipeline échoue et le « if » conclut à l'absence. Une règle trouvait sans le dire.
# D'où « grep … >/dev/null » : grep lit toute son entrée, le statut est le sien.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0
add() { echo "  ✗ $1"; fail=1; }
MSG_SOCLE="le rendre au kit, ou le sortir du socle par ADR du projet ; dans le kit : bash harness/socle.sh --regenerer"

# G1 — pas de mot de passe en dur dans le code.
if grep -rniE 'password[[:space:]]*[:=][[:space:]]*"[^"]{3,}"' "$ROOT/src" 2>/dev/null | grep -v 'DB_PASSWORD' >/dev/null; then
  add "G1: secret potentiel en dur dans src/"
fi

# G2 — chaque *.up.sql a son *.down.sql ; SQL portable (gabarit et module de mesure).
for up in "$ROOT"/database/migrations/pending/*.up.sql "$ROOT"/database/mesure/*.up.sql; do
  down="${up/.up.sql/.down.sql}"
  [ -f "$down" ] || add "G2: migration sans réversion : $(basename "$up")"
  if sed 's/--.*//' "$up" | grep -iE '\bNOW\(\)|\bSERIAL\b|\bAUTO_INCREMENT\b' >/dev/null; then
    add "G2: SQL non portable (NOW()/SERIAL/AUTO_INCREMENT) dans $(basename "$up")"
  fi
done

# G3 — aucun compte posé par migration (foyer#32) : un compte de démonstration à mot de passe connu
# finit en production. Les comptes naissent par `accounts create` ou par l'inscription ouverte.
if cat "$ROOT"/database/migrations/pending/*.up.sql | sed 's/--.*//' | grep -iE 'INSERT[[:space:]]+INTO[[:space:]]+accounts' >/dev/null; then
  add "G3: une migration pose un compte (INSERT INTO accounts)"
fi

# H1 — domaine + application ne dépendent d'aucune infra. On cible les VRAIS usages de crate
# (`use X` ou `X::`), commentaires retirés — pas les noms de méthode (ex. le port `uuid()`).
CRATES='actix_web|actix_files|actix|sqlx|sea_orm|serde_json|serde|chrono|uuid|tokio'
if find "$ROOT/src/domain" "$ROOT/src/application" -name '*.rs' -print0 2>/dev/null \
     | xargs -0 sed 's://.*::' 2>/dev/null \
     | grep -E "(use[[:space:]]+($CRATES))|(($CRATES)::)" >/dev/null; then
  add "H1: dépendance infrastructure dans une couche pure (domain/application)"
fi

# C1 — contrat OpenAPI présent. Le code le tient : tests/contrat.rs (gate unit), réponses réelles :
# gate conformite ; le drift d'api.ts : gate contrat.
[ -f "$ROOT/openapi/todos.openapi.json" ] || add "C1: openapi/todos.openapi.json absent"

# K1 — socle du kit intact (foyer#70) : chaque fichier de socle.txt a l'empreinte de socle.sha256.
if [ -f "$ROOT/socle.txt" ]; then
  if [ ! -f "$ROOT/socle.sha256" ]; then add "K1: socle.sha256 absent"; else
    while read -r f; do
      attendue="$(awk -v f="$f" '$2 == f {print $1}' "$ROOT/socle.sha256")"
      if [ -z "$attendue" ]; then add "K1: $f est dans socle.txt sans empreinte dans socle.sha256"
      elif [ ! -f "$ROOT/$f" ] || [ "$(sha256sum "$ROOT/$f" | cut -d' ' -f1)" != "$attendue" ]; then
        add "K1: fichier du socle modifié : $f ($MSG_SOCLE)"
      fi
    done < <(grep -vE '^[[:space:]]*(#|$)' "$ROOT/socle.txt")
  fi
fi

if [ "$fail" = 0 ]; then echo "verify: 🟢 tous les invariants sont verts."; else echo "verify: 🔴"; fi
exit "$fail"
