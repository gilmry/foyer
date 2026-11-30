# Back et voyant de l'atelier : PHP du kit (même base que docker/php.Dockerfile : php-cli,
# pdo_mysql, Composer), et les points de montage de vendor/ et var/ créés d'avance au nom de
# l'utilisateur 1000 : Docker recopie ce propriétaire dans les volumes neufs montés là.
ARG PHP_VERSION=8.3
FROM php:${PHP_VERSION}-cli
RUN apt-get update -y && apt-get install -y --no-install-recommends unzip git \
    && rm -rf /var/lib/apt/lists/*
RUN docker-php-ext-install pdo_mysql >/dev/null
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer
RUN useradd -u 1000 -m dev && mkdir -p /workspace/vendor /workspace/var && chown -R dev /workspace
USER dev
WORKDIR /workspace
