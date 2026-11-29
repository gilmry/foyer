#!/usr/bin/env bash
# Voyant d'architecture de l'atelier. À chaque changement dans src/, database/ ou openapi/, il
# rejoue le gate `verify` (harness/verify.sh : grep et fichiers, rien d'autre) et écrit son
# verdict dans atelier/etat/architecture.json. La page de pilotage l'affiche ; l'agent le lit.
# C'est un outil externe qui objective le résultat, pas la bonne volonté de l'agent.
set -u
cd /workspace
SORTIE="${GARDE_SORTIE:-/etat}"
INTERVALLE="${GARDE_INTERVALLE:-2}"

empreinte() { find src database openapi -type f -printf '%T@ %s %p\n' 2>/dev/null | sort | md5sum; }

ecrire() {  # statut, rapport : écriture atomique, la page ne lit jamais un fichier à moitié écrit
  node -e 'process.stdout.write(JSON.stringify({statut: process.argv[1], gate: "verify",
    commande: "bash harness/verify.sh", quand: new Date().toISOString(), rapport: process.argv[2]}))' \
    "$1" "$2" > "$SORTIE/architecture.json.tmp" && mv -f "$SORTIE/architecture.json.tmp" "$SORTIE/architecture.json"
}

precedente=""
while :; do
  e="$(empreinte)"
  if [ "$e" != "$precedente" ]; then
    precedente="$e"
    rapport="$(bash harness/verify.sh 2>&1)"; code=$?
    if [ "$code" = 0 ]; then statut=vert; else statut=rouge; fi
    ecrire "$statut" "$rapport"
    echo "[garde] architecture $statut"
  fi
  sleep "$INTERVALLE"
done
