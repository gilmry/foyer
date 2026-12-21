#!/usr/bin/env bash
# Gate `restauration-cle` (ADR-005 §12) : le cluster OpenBao est perdu, le dépôt suffit à tout
# rouvrir. Mêmes outils (`harness/secrets/`) et même gate que kit-actix et kit-php.
#
# Scénario, sur un projet jetable (deux détenteurs age jetables, rien de réel) :
#   1. la clé maîtresse naît dans le dépôt (SOPS, deux destinataires age), puis est importée
#      dans un OpenBao vide ; une clé de personne est enveloppée par elle ;
#   2. OpenBao est détruit (mode dev : son état part avec lui) ;
#   3. un OpenBao neuf reçoit la clé depuis le dépôt, **avec l'identité du second détenteur** :
#      la clé de personne enveloppée avant la panne se désenveloppe à l'identique ;
#   4. rotation : une v2 née dans le dépôt, importée, puis nouvelle perte et restauration :
#      les deux versions reviennent, une enveloppe v1 comme une v2 se rouvrent ;
#   5. identité de secours protégée par phrase de passe (age -p, ADR-005 §12) : ouverte au terminal,
#      refusée sans terminal ou avec une mauvaise phrase ;
#   6. refus : une seule clé age, une clé déjà présente hors dépôt, un secret en clair.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/harness/ensure-images.sh"; ensure_secrets_image
OUTIL="$ROOT/harness/secrets/cle-maitresse.sh"
BASE="http://127.0.0.1:$OPENBAO_PORT"
export OPENBAO_ADDR="$BASE" OPENBAO_JETON="$OPENBAO_JETON_DEV" OPENBAO_CLE=restauration-gate

echecs=0
ok() { echo "  ✓ $1"; }
ko() { echo "  ✗ $1"; echecs=$((echecs + 1)); }
verifier() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (attendu « $2 », obtenu « $3 »)"; fi; }

PROJET="$(mktemp -d)"; IDS="$(mktemp -d)"
trap 'docker stop "$OPENBAO_NOM" >/dev/null 2>&1 || true; rm -rf "$PROJET" "$IDS"' EXIT
chmod 755 "$PROJET"; mkdir -p "$PROJET/secrets"
export KIT_PROJET="$PROJET"

for d in a b c; do
  docker run --rm todo-kit-secrets:local age-keygen 2>/dev/null > "$IDS/$d.txt"
done
pub() { grep -o 'age1[0-9a-z]*' "$IDS/$1.txt" | head -1; }

perdre_openbao() { docker stop "$OPENBAO_NOM" >/dev/null 2>&1 || true; for _ in $(seq 1 20); do docker ps -q --filter name="^$OPENBAO_NOM\$" | grep -q . || break; sleep 0.5; done; ensure_openbao; }
bao() { curl -s -H "X-Vault-Token: $OPENBAO_JETON" "$@"; }
envelopper() { bao -X POST "$BASE/v1/transit/datakey/plaintext/$OPENBAO_CLE" -d '{}'; }
ouvrir() { bao -X POST "$BASE/v1/transit/decrypt/$OPENBAO_CLE" -d "{\"ciphertext\":\"$1\"}" | jq -r '.data.plaintext // "refus"'; }

echo "[refus]"
printf '%s # détenteur A\n' "$(pub a)" > "$PROJET/secrets/destinataires-age.txt"
if "$OUTIL" creer >/dev/null 2>&1; then ko "une seule clé age est refusée"; else ok "une seule clé age est refusée"; fi
printf '%s # détenteur A\n%s # détenteur B\n' "$(pub a)" "$(pub b)" > "$PROJET/secrets/destinataires-age.txt"

echo "[1. naissance dans le dépôt, import]"
perdre_openbao
"$OUTIL" creer >/dev/null
"$OUTIL" verifier >/dev/null && ok "le secret est ouvrable par deux clés age, aucune valeur en clair" || ko "verifier"
if "$OUTIL" creer >/dev/null 2>&1; then ko "on n'écrase pas une clé maîtresse"; else ok "on n'écrase pas une clé maîtresse"; fi
if SOPS_AGE_KEY_FILE="$IDS/c.txt" "$OUTIL" importer >/dev/null 2>&1; then ko "un tiers sans clé age ne déchiffre pas"; else ok "un tiers sans clé age ne déchiffre pas"; fi
SOPS_AGE_KEY_FILE="$IDS/a.txt" "$OUTIL" importer >/dev/null
d1=$(envelopper); clair1=$(jq -r .data.plaintext <<<"$d1"); env1=$(jq -r .data.ciphertext <<<"$d1")
verifier "une clé de personne est enveloppée en v1" "vault:v1" "${env1%%:*}:$(cut -d: -f2 <<<"$env1")"

echo "[2–3. perte d'OpenBao, restauration par le second détenteur]"
perdre_openbao
verifier "OpenBao neuf : l'enveloppe ne s'ouvre plus" "refus" "$(ouvrir "$env1")"
SOPS_AGE_KEY_FILE="$IDS/b.txt" "$OUTIL" importer >/dev/null
verifier "après restauration : la clé de personne revient à l'identique" "$clair1" "$(ouvrir "$env1")"
SOPS_AGE_KEY_FILE="$IDS/b.txt" "$OUTIL" importer >/dev/null && ok "réimporter est sans effet (idempotent)" || ko "réimport"

echo "[4. rotation née dans le dépôt]"
SOPS_AGE_KEY_FILE="$IDS/a.txt" "$OUTIL" tourner >/dev/null
SOPS_AGE_KEY_FILE="$IDS/a.txt" "$OUTIL" importer >/dev/null
d2=$(envelopper); clair2=$(jq -r .data.plaintext <<<"$d2"); env2=$(jq -r .data.ciphertext <<<"$d2")
verifier "après rotation : nouvelle enveloppe en v2" "v2" "$(cut -d: -f2 <<<"$env2")"
perdre_openbao
SOPS_AGE_KEY_FILE="$IDS/b.txt" "$OUTIL" importer >/dev/null
verifier "restauration : l'enveloppe v1 se rouvre" "$clair1" "$(ouvrir "$env1")"
verifier "restauration : l'enveloppe v2 se rouvre" "$clair2" "$(ouvrir "$env2")"

echo "[5. identité de secours protégée par phrase de passe]"
TAPER="$ROOT/harness/secrets/taper-phrase.py"
PHRASE=phrase-jetable python3 -I "$TAPER" docker run --rm -it -v "$IDS":/w -w /w todo-kit-secrets:local age -p -o b.age b.txt >/dev/null
verifier "l'identité protégée est chiffrée par age" "age-encryption.org/v1" "$(head -1 "$IDS/b.age")"
perdre_openbao
if SOPS_AGE_KEY_FILE="$IDS/b.age" "$OUTIL" importer </dev/null >/dev/null 2>&1; then ko "sans terminal : refus"; else ok "sans terminal : refus (la phrase est demandée, jamais lue d'un fichier)"; fi
if PHRASE=fausse SOPS_AGE_KEY_FILE="$IDS/b.age" python3 -I "$TAPER" "$OUTIL" importer >/dev/null 2>&1; then ko "mauvaise phrase : refus"; else ok "mauvaise phrase : refus"; fi
PHRASE=phrase-jetable SOPS_AGE_KEY_FILE="$IDS/b.age" python3 -I "$TAPER" "$OUTIL" importer >/dev/null 2>&1 || true
verifier "bonne phrase : restauration, l'enveloppe v2 se rouvre" "$clair2" "$(ouvrir "$env2")"
if grep -q $'\r' "$PROJET/secrets/cle-maitresse.sops.yaml"; then ko "le terminal ne pollue pas le secret"; else ok "le terminal ne pollue pas le secret"; fi

echo "[6. refus à l'import]"
perdre_openbao
bao -o /dev/null -X POST "$BASE/v1/transit/keys/$OPENBAO_CLE"
if SOPS_AGE_KEY_FILE="$IDS/a.txt" "$OUTIL" importer >/dev/null 2>&1; then ko "une clé née hors dépôt n'est pas recouverte"; else ok "une clé née hors dépôt n'est pas recouverte"; fi
sed -i 's/octets: ENC\[[^]]*\]/octets: AAAA/' "$PROJET/secrets/cle-maitresse.sops.yaml"
if "$OUTIL" verifier >/dev/null 2>&1; then ko "une clé en clair dans le dépôt est détectée"; else ok "une clé en clair dans le dépôt est détectée"; fi

echo "restauration-cle: $([ "$echecs" -eq 0 ] && echo 🟢 || echo 🔴) ($echecs échecs)"
[ "$echecs" -eq 0 ]
