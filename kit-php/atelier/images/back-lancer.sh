#!/usr/bin/env bash
# Back de l'atelier : dépendances Composer dans leur volume, migrations, puis le serveur intégré de
# PHP par le même contrôleur frontal que sur l'hébergeur (harness/dev-router.php).
# PHP relit le code à chaque requête ; seul le conteneur compilé de Symfony (var/cache/, noyau en
# « prod » sans débogage) ne se recalcule pas tout seul. Le back le vide donc à chaque sauvegarde
# dans src/ ou dans la configuration, et l'écrit dans son journal : « [back] rechargé ».
set -euo pipefail
cd /workspace
export COMPOSER_CACHE_DIR=/tmp/composer HOME=/tmp
composer install --no-interaction --no-progress --no-dev 2>&1 | tail -3
php bin/migrate.php up
empreinte() { find src composer.lock -type f -printf '%T@ %s %p\n' 2>/dev/null | sort | md5sum; }
rm -rf var/cache/*
php -S 0.0.0.0:8080 -t public harness/dev-router.php &
serveur=$!
precedente="$(empreinte)"
while kill -0 "$serveur" 2>/dev/null; do
  sleep 1
  e="$(empreinte)"
  if [ "$e" != "$precedente" ]; then
    precedente="$e"
    rm -rf var/cache/*
    echo "[back] rechargé"
  fi
done
wait "$serveur"
