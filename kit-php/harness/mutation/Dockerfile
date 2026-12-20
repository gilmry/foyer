# Image du gate `mutation` (harness/run-mutation.sh) : l'image du kit + PCOV, le pilote de
# couverture qu'Infection exige pour choisir les tests de chaque mutant (PHPUnit 11 n'accepte plus
# phpdbg). Jamais livrée : elle ne sert qu'au harnais. Construite à la volée, sous le tag
# todo-kit-php-mutation:local, depuis todo-kit-php:local.
FROM todo-kit-php:local
RUN pecl install pcov-1.0.12 >/dev/null && docker-php-ext-enable pcov
