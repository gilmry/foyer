# Triage du SAST — kit-php

Le gate est au plancher depuis le 2026-12-20 (décision du PO du 2026-12-02, étendue au kit PHP par
le nivellement des kits) : il rougit sur tout constat absent de `acceptes.txt`. Chaque constat est
corrigé, accepté avec sa raison (ici, et une ligne dans `acceptes.txt`), ou devient une story. Ce
fichier garde les constats **acceptés**, pour qu'ils ne soient pas rejugés à chaque passage. Un
constat nouveau, absent d'ici, est à trier.

Les règles sont celles de `kit-fastapi` portées en PHP, sous les mêmes identifiants, plus
`entree-brute-vers-un-puits` (analyse de flux : un superglobal qui atteint une inclusion, une sortie
HTML, un en-tête ou un chemin de fichier).

## Premier passage (2026-12-20, Opengrep v2.1.0, 8 règles locales)

Analysés : `src/`, `bin/`, `public/`. Quatre constats, tous acceptés :

| Règle | Fichier | Raison de l'acceptation |
|---|---|---|
| `sql-construit-par-interpolation` | `src/Adapter/Migration/Migrator.php` (`up`, `down`, `ensureTable`, `applied`) | la concaténation porte sur la constante de classe `self::TABLE` (nom de la table de suivi des migrations), jamais sur une valeur ; les valeurs passent en paramètres |

Ces quatre acceptations tiennent tant que ce qui est concaténé reste une constante de la classe. La
règle reste active : une cinquième occurrence sera à trier.

## Témoin

Une requête construite par concaténation d'une valeur reçue, posée exprès dans
`src/Adapter/Todo/TodoQueries.php` sur une copie jetable du kit, fait rougir le gate
(`sql-construit-par-interpolation src/Adapter/Todo/TodoQueries.php : 1 constat(s), 0 accepté(s)`).
