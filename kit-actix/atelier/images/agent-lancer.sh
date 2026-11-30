#!/bin/sh
# Ouvre le harnais choisi (AGENT_HARNAIS=claude par défaut, ou opencode) ; à sa sortie, un shell.
# AGENT_HARNAIS=shell ouvre le shell tout de suite, sans modèle : c'est ce que joue le gate ui-foyer.
case "${AGENT_HARNAIS:-claude}" in
  claude)   claude || true ;;
  opencode) opencode || true ;;
  shell)    ;;
  *) echo "AGENT_HARNAIS inconnu : « $AGENT_HARNAIS » (claude, opencode ou shell)" ;;
esac
exec bash
