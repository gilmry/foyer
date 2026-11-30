#!/usr/bin/env bash
# Démarrage d'une instance de pilote lancée par le cockpit (pilote/signaux.md, règle 5).
# L'ordre est un fichier monté en lecture seule, écrit par le lanceur ; il est validé ici, puis
# l'instance écrit ses événements role et skill au journal du produit (règle 3, point 4) et ouvre
# le terminal web sous /pilotes/<produit>/terminal, derrière la page du cockpit.
set -euo pipefail
cd /workspace
node /cockpit/consigne.mjs /ordre/ordre.json /tmp/consigne.txt /tmp/evenements.txt
pour="$(node -e 'process.stdout.write(JSON.parse(require("fs").readFileSync("/ordre/ordre.json","utf8")).pour)')"
if [ -f harness/evenement.sh ]; then
  while read -r type nom; do
    FOYER_PILOTE="$pour" bash harness/evenement.sh "$type" "$nom" || true
  done < /tmp/evenements.txt
else
  echo "instance : harness/evenement.sh absent du produit, aucun événement écrit." >&2
fi
# -d 3 : au niveau « notice », ttyd écrirait identifiant et mot de passe (base64) dans son journal.
exec ttyd -d 3 -W -b "/pilotes/${FOYER_PRODUIT}/terminal" -p 7681 -c "${TTYD_USER}:${TTYD_PASS}" bash /cockpit/session.sh
