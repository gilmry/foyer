#!/usr/bin/env bash
# Voyant d'architecture de l'atelier. À chaque changement dans app/, tests/, database/ ou openapi/,
# il rejoue les gates `verify` et `architecture` (harness/structure.sh) et écrit leur verdict dans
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
export PYTHONDONTWRITEBYTECODE=1
# Le code est monté en lecture seule : le rapport de C1 (opérations à servir) va avec le verdict.
export C1_RAPPORTS="$SORTIE/contrat"

# Le bytecode n'est pas du code : il ne déclenche pas de passage.
empreinte() {
  find app tests database openapi harness/architecture-ecarts.txt -type f -not -path '*/__pycache__/*' \
    -not -name '*.pyc' -printf '%T@ %s %p\n' 2>/dev/null | sort | md5sum
}

ecrire() {  # statut, rapport : écriture atomique, la page ne lit jamais un fichier à moitié écrit
  python3 -c 'import json, sys, datetime
print(json.dumps({"statut": sys.argv[1], "mode": sys.argv[3], "gate": "verify + architecture + perimetre",
  "commande": "bash harness/structure.sh && bash harness/perimetre.sh",
  "quand": datetime.datetime.now(datetime.timezone.utc).isoformat(), "rapport": sys.argv[2]}, ensure_ascii=False))' \
    "$1" "$2" "$MODE" > "$SORTIE/architecture.json.tmp" && mv -f "$SORTIE/architecture.json.tmp" "$SORTIE/architecture.json"
}

precedente=""
while :; do
  # Empreinte d'entrée : posée au premier passage de la session (lancer.sh l'efface à chaque lancement).
  [ -f "$SORTIE/perimetre-base.txt" ] || PERIMETRE_BASE="$SORTIE/perimetre-base.txt" bash harness/perimetre.sh --base
  e="$(empreinte)"
  if [ "$e" != "$precedente" ]; then
    precedente="$e"
    rapport="$(bash harness/structure.sh 2>&1)"; c1=$?
    rapport="$rapport"$'\n'"$(PERIMETRE_BASE="$SORTIE/perimetre-base.txt" bash harness/perimetre.sh 2>&1)"; c3=$?
    if [ "$c1" != 0 ]; then statut=rouge
    elif [ "$c3" != 0 ]; then statut=arbitrage
    else statut=vert; fi
    ecrire "$statut" "$rapport"
    echo "[garde] voyant $statut"
  fi
  sleep "$INTERVALLE"
done
