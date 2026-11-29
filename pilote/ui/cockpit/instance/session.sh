#!/usr/bin/env bash
# Une connexion au terminal de l'instance. ttyd lance ce script à chaque connexion : la consigne
# n'est donnée qu'à la première ; les suivantes reprennent la conversation (Claude Code) ou
# rouvrent le harnais. AGENT_HARNAIS=shell : la consigne affichée, puis un shell (gate du cockpit).
cd /workspace
premiere=0; [ -f /tmp/consigne-donnee ] || { premiere=1; : > /tmp/consigne-donnee; }
case "${AGENT_HARNAIS:-claude}" in
  claude)
    if [ "$premiere" = 1 ]; then claude "$(cat /tmp/consigne.txt)" || true; else claude --continue || true; fi ;;
  opencode)
    cat /tmp/consigne.txt; opencode || true ;;
  shell)
    cat /tmp/consigne.txt ;;
esac
exec bash
