# Dépôt Foyer absent

Monté sur `/foyer` dans l'agent quand `atelier/lancer.sh` ne trouve pas le dépôt Foyer (ni le dépôt
parent, ni `../foyer`, ni `FOYER_DEPOT`). L'atelier fonctionne ; les commandes `/foyer-*` et les
sous-agents `foyer-*` du projet n'ont alors rien à lire. Relancer avec
`FOYER_DEPOT=<chemin du dépôt Foyer> bash atelier/lancer.sh`.
