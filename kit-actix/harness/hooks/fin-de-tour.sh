#!/usr/bin/env bash
# Hook « Stop » de Claude Code (.claude/settings.json du kit) : l'agent ne termine pas son tour
# tant que l'architecture est rouge. Code 2 = fin de tour refusée, la sortie d'erreur est rendue à
# l'agent, qui corrige. Garde-fou contre une boucle sans fin : après trois refus d'affilée, le tour
# se termine, avec un message pour l'humain ; le commit reste refusé (hook pre-commit).
# Dans l'atelier (FOYER_ATELIER=1, posé par atelier/compose.yml), il tient aussi le périmètre de la
# retouche UX : un tour qui a touché le contrat, le domaine, l'application ou les migrations est
# refusé (harness/perimetre.sh) ; l'agent remet ces fichiers en l'état et rédige une demande de
# changement de domaine dans docs/demandes-domaine/.
cd "${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}" || exit 0
cat >/dev/null   # entrée JSON du harnais : non utilisée
compteur="${TMPDIR:-/tmp}/kit-fin-de-tour-$(pwd | md5sum | cut -c1-12)"
sortie="$(bash harness/verify.sh 2>&1)"; c1=$?
sortie="$sortie"$'\n'"$(bash harness/architecture.sh 2>&1)"; c2=$?
c3=0
if [ "${FOYER_ATELIER:-0}" = 1 ]; then sortie="$sortie"$'\n'"$(bash harness/perimetre.sh 2>&1)"; c3=$?; fi
if [ "$c1" = 0 ] && [ "$c2" = 0 ] && [ "$c3" = 0 ]; then rm -f "$compteur"; exit 0; fi
n=$(( $(cat "$compteur" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$compteur"
if [ "$n" -gt 3 ]; then
  rm -f "$compteur"
  echo "Architecture rouge ou arbitrage en attente après trois tentatives : l'humain doit trancher. Rien ne se committera ainsi." >&2
  exit 0
fi
{
  if [ "$c1" != 0 ] || [ "$c2" != 0 ]; then
    echo "Fin de tour refusée : l'architecture du kit est rouge (tentative $n sur 3)."
  else
    echo "Fin de tour refusée : la retouche sort de l'îlot, c'est un arbitrage (tentative $n sur 3)."
  fi
  echo "$sortie"
  echo "Corrige avant toute autre chose (règles : AGENTS.md, « Architecture et sa loi » et « Dans l'atelier »)."
} >&2
exit 2
