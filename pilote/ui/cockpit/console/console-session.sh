#!/usr/bin/env bash
# Une connexion au terminal web rejoint la session tmux « foyer » si elle existe, sinon la crée :
# fermer l'onglet sur un appareil et le rouvrir sur un autre retrouve le même travail.
cd "${CONSOLE_DEPART:-$HOME}" 2>/dev/null || cd "$HOME"
exec tmux new-session -A -s foyer
