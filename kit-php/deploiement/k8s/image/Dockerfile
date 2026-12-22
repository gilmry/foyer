# Image d'exécution : la version construite par harness/e2e-k8s.sh comme pour l'hébergement
# infogéré (public/, src/, bin/, database/, vendor/ sans les dépendances de dev, cache du noyau
# préchauffé AU CHEMIN /app) sur FrankenPHP Alpine. Paquets mis à jour, pdo_mysql ajouté,
# configuration PHP de production ; puis le shell, busybox et apk sont retirés : il ne reste que
# frankenphp et php, sous l'utilisateur 65532. La capacité de fichier cap_net_bind_service de
# l'image amont est retirée (la copie ne la garde pas) : sans élévation de privilèges ni capacité,
# le noyau refuse d'exécuter un binaire qui en porte une, et le service écoute sur 8080.
ARG RUNTIME_IMAGE
FROM ${RUNTIME_IMAGE}
RUN apk upgrade --no-cache \
 && install-php-extensions pdo_mysql \
 && cp "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini" \
 && cp /usr/local/bin/frankenphp /tmp/frankenphp && mv /tmp/frankenphp /usr/local/bin/frankenphp \
 && printf 'expose_php = Off\ndisplay_errors = Off\nlog_errors = On\nerror_log = /dev/stderr\n' > "$PHP_INI_DIR/conf.d/zz-kit.ini" \
 && rm -rf /usr/local/bin/install-php-extensions /usr/local/bin/docker-php-* /usr/local/bin/pecl \
      /usr/local/bin/pear* /usr/local/bin/phpize /usr/local/bin/php-config /usr/src/* /var/cache/apk/*
COPY --chown=0:0 version /app
# Le pendant de public/.htaccess (fichiers cachés refusés, en-têtes des fichiers statiques).
COPY --chown=0:0 Caddyfile /etc/frankenphp/Caddyfile
# Dernière couche : plus de shell ni de gestionnaire de paquets (rm est lui-même busybox).
RUN rm -f /sbin/apk /bin/sh /bin/ash \
 && /bin/busybox rm -f /bin/busybox
ENV XDG_CONFIG_HOME=/tmp/caddy XDG_DATA_HOME=/tmp/caddy KIT_VAR_DIR=/tmp/var
USER 65532:65532
WORKDIR /app
ENTRYPOINT []
CMD ["frankenphp", "run", "--config", "/etc/frankenphp/Caddyfile"]
