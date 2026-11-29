#!/usr/bin/env bash
# Hook « Stop » de Claude Code (.claude/settings.json du kit) : l'agent ne termine pas son tour
# tant que l'architecture est rouge. Code 2 = fin de tour refusée, la sortie d'erreur est rendue à
# l'agent, qui corrige. Garde-fou contre une boucle sans fin : après trois refus d'affilée, le tour
# se termine, avec un message pour l'humain ; le commit reste refusé (hook pre-commit).
cd "${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}" || exit 0
cat >/dev/null   # entrée JSON du harnais : non utilisée
compteur="${TMPDIR:-/tmp}/kit-fin-de-tour-$(pwd | md5sum | cut -c1-12)"
sortie="$(bash harness/verify.sh 2>&1)"; c1=$?
sortie="$sortie"$'\n'"$(bash harness/architecture.sh 2>&1)"; c2=$?
if [ "$c1" = 0 ] && [ "$c2" = 0 ]; then rm -f "$compteur"; exit 0; fi
n=$(( $(cat "$compteur" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$compteur"
if [ "$n" -gt 3 ]; then
  rm -f "$compteur"
  echo "Architecture toujours rouge après trois tentatives : l'humain doit trancher. Rien ne se committera en rouge." >&2
  exit 0
fi
{
  echo "Fin de tour refusée : l'architecture du kit est rouge (tentative $n sur 3)."
  echo "$sortie"
  echo "Corrige ces écarts avant toute autre chose (règles : AGENTS.md, « Architecture et sa loi »)."
} >&2
exit 2
