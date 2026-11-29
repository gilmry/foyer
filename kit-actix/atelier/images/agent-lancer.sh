#!/bin/sh
# Ouvre le harnais choisi (AGENT_HARNAIS=claude par défaut, ou opencode) ; à sa sortie, un shell.
case "${AGENT_HARNAIS:-claude}" in
  claude)   claude || true ;;
  opencode) opencode || true ;;
  *) echo "AGENT_HARNAIS inconnu : « $AGENT_HARNAIS » (claude ou opencode)" ;;
esac
exec bash
