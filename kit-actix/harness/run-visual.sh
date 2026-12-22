#!/usr/bin/env bash
# Gate `visuel` — régression d'apparence par goldens (Chromium). VISUAL_MODE=capture|compare.
# Le harnais crée un compte (inscription ouverte par serve.sh, mot de passe tiré à chaque fois),
# y sème le parcours de référence par l'API (session + en-tête anti-falsification), puis le
# navigateur se connecte par le formulaire.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${VISUAL_MODE:-compare}"
BASE=http://127.0.0.1:8080
source "$ROOT/harness/ensure-images.sh"; ensure_visual_image; ensure_visual_modules

cid=$(bash "$ROOT/harness/serve.sh")
T="$(mktemp -d)"; chmod 700 "$T"
trap 'docker stop "$cid" >/dev/null 2>&1 || true; rm -rf "$T"' EXIT

# Compte et données stables (le courriel s'affiche : il est fixe ; le mot de passe, lui, est tiré).
EMAIL=demo@exemple.test
MDP="$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '{"email":"%s","password":"%s"}' "$EMAIL" "$MDP" > "$T/compte.json"
curl -sf -o /dev/null -X POST "$BASE/api/auth/register" -H 'Content-Type: application/json' --data-binary "@$T/compte.json"
# Connexion en deux temps (ADR-009) : le harnais enrôle le compte, la clé reste dans compte.json.2fa.
python3 -I -B "$ROOT/harness/connexion.py" session "$BASE" "$T/compte.json" > "$T/session"
sed -n 1p "$T/session" > "$T/cookie.h"; sed -n 2p "$T/session" > "$T/csrf.h"
# Une seconde entre deux créations : la liste est triée par created_at (à la seconde) puis par
# UUID aléatoire ; trois tâches créées dans la même seconde s'affichent dans un ordre tiré au sort.
for t in "acheter du pain" "réviser Foyer" "préparer la démo"; do
  curl -sf -o /dev/null -H "@$T/cookie.h" -H "@$T/csrf.h" -X POST "$BASE/api/todos" -H 'Content-Type: application/json' -d "{\"title\":\"$t\"}"
  sleep 1.1
done
# Le compte est enrôlé : sa clé et le pas suivant le dernier accepté vont au navigateur (environnement).
TOTP="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["totp"])' "$T/compte.json.2fa")"
PAS="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["dernier_pas"] + 1)' "$T/compte.json.2fa")"
# Un compte neuf, qui enrôlera son second facteur dans le navigateur.
NEUF=neuf@exemple.test
MDP_NEUF="$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '{"email":"%s","password":"%s"}' "$NEUF" "$MDP_NEUF" > "$T/neuf.json"
curl -sf -o /dev/null -X POST "$BASE/api/auth/register" -H 'Content-Type: application/json' --data-binary "@$T/neuf.json"

# Sans exec : le trap doit arrêter le serveur une fois la comparaison finie.
docker run --rm --network host -v "$ROOT":/app -w /app/harness/visual \
  -e VISUAL_MODE="$MODE" -e VISUAL_BASE_URL="$BASE" -e VISUAL_EMAIL="$EMAIL" -e VISUAL_PASSWORD="$MDP" \
  -e VISUAL_TOTP="$TOTP" -e VISUAL_PAS="$PAS" -e VISUAL_NEW_EMAIL="$NEUF" -e VISUAL_NEW_PASSWORD="$MDP_NEUF" \
  todo-kit-visual:local node visual.mjs
