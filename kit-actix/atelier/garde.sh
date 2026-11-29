#!/usr/bin/env bash
# Voyant d'architecture de l'atelier. À chaque changement dans src/, tests/, database/ ou
# openapi/, il rejoue les gates `verify` et `architecture` (harness/verify.sh et
# harness/architecture.sh : grep et fichiers, rien d'autre) et écrit leur verdict dans
# atelier/etat/architecture.json. La page de pilotage l'affiche ; l'agent le lit.
# Il tient aussi le périmètre de la retouche (harness/perimetre.sh) : à l'entrée en session, il pose
# l'empreinte du contrat, du domaine, de l'application et des migrations ; si la retouche y touche,
# le voyant passe à « arbitrage ». Ordre de gravité : rouge, puis arbitrage, puis vert.
# C'est un outil externe qui objective le résultat, pas la bonne volonté de l'agent.
set -u
cd /workspace
SORTIE="${GARDE_SORTIE:-/etat}"
MODE="${ATELIER_MODE:-complet}"   # complet (base et back réels) ou maquette (API simulée)
INTERVALLE="${GARDE_INTERVALLE:-2}"

empreinte() { find src tests database openapi harness/architecture-ecarts.txt -type f -printf '%T@ %s %p\n' 2>/dev/null | sort | md5sum; }

ecrire() {  # statut, rapport : écriture atomique, la page ne lit jamais un fichier à moitié écrit
  node -e 'process.stdout.write(JSON.stringify({statut: process.argv[1], mode: process.argv[3], gate: "verify + architecture + perimetre",
    commande: "bash harness/verify.sh && bash harness/architecture.sh && bash harness/perimetre.sh", quand: new Date().toISOString(), rapport: process.argv[2]}))' \
    "$1" "$2" "$MODE" > "$SORTIE/architecture.json.tmp" && mv -f "$SORTIE/architecture.json.tmp" "$SORTIE/architecture.json"
}

# État du pilote pour l'UI Foyer (atelier/pilote-etat.mjs) : le journal .foyer/evenements.jsonl et
# le registre, validés ici, rendus dans /etat/pilote.json ; la page ne lit que ce fichier.
empreinte_pilote() { find .foyer PROJET.md RELEASE.md RETROFIT.md -maxdepth 1 -type f -printf '%T@ %s %p\n' 2>/dev/null | sort | md5sum; }

precedente=""; precedente_pilote=""
while :; do
  p="$(empreinte_pilote)"
  if [ "$p" != "$precedente_pilote" ]; then
    precedente_pilote="$p"
    node /workspace/atelier/pilote-etat.mjs /workspace "$SORTIE/pilote.json" || echo "[garde] état du pilote illisible"
  fi
  # Empreinte d'entrée : posée au premier passage de la session (lancer.sh l'efface à chaque lancement).
  [ -f "$SORTIE/perimetre-base.txt" ] || PERIMETRE_BASE="$SORTIE/perimetre-base.txt" bash harness/perimetre.sh --base
  e="$(empreinte)"
  if [ "$e" != "$precedente" ]; then
    precedente="$e"
    rapport="$(bash harness/verify.sh 2>&1)"; c1=$?
    rapport="$rapport"$'\n'"$(bash harness/architecture.sh 2>&1)"; c2=$?
    rapport="$rapport"$'\n'"$(PERIMETRE_BASE="$SORTIE/perimetre-base.txt" bash harness/perimetre.sh 2>&1)"; c3=$?
    if [ "$c1" != 0 ] || [ "$c2" != 0 ]; then statut=rouge
    elif [ "$c3" != 0 ]; then statut=arbitrage
    else statut=vert; fi
    ecrire "$statut" "$rapport"
    echo "[garde] voyant $statut"
  fi
  sleep "$INTERVALLE"
done
