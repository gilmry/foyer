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

Analysés au premier passage : `src/`, `bin/`, `public/`. Quatre constats, tous acceptés :

| Règle | Fichier | Raison de l'acceptation |
|---|---|---|
| `sql-construit-par-interpolation` | `src/Adapter/Migration/Migrator.php` (`up`, `down`, `ensureTable`, `applied`) | la concaténation porte sur la constante de classe `self::TABLE` (nom de la table de suivi des migrations), jamais sur une valeur ; les valeurs passent en paramètres |

Ces quatre acceptations tiennent tant que ce qui est concaténé reste une constante de la classe. La
règle reste active : une cinquième occurrence sera à trier.

| Règle | Fichier | Raison de l'acceptation (2026-12-22, seconde barrière, ADR-004) |
|---|---|---|
| `sql-construit-par-interpolation` | `src/Adapter/Migration/Cloisonnement.php` (`accorder`, un `GRANT`) | `GRANT` n'admet pas de paramètres liés pour ses identifiants ; le compte et l'hôte viennent de la configuration de l'instance, les objets du catalogue de la base ; tous sont vérifiés par expression régulière (lettres, chiffres, `_` ; hôte : `%`, `.`, `-` en plus) AVANT d'être cités, sinon l'outil s'arrête ; aucune entrée de requête HTTP n'y arrive (joué par `bin/migrate.php` seulement) |

## Témoin

Une requête construite par concaténation d'une valeur reçue, posée exprès dans
`src/Adapter/Todo/TodoQueries.php` sur une copie jetable du kit, fait rougir le gate
(`sql-construit-par-interpolation src/Adapter/Todo/TodoQueries.php : 1 constat(s), 0 accepté(s)`).

## Échec fermé et règles du front (2026-12-20)

Le verdict est `harness/sast_verdict.py`, le même que kit-fastapi à une extension près (`.php`
dans les fichiers analysés). Une ligne d'`acceptes.txt` doit avoir sa raison ici (le nom de la règle
et le chemin du fichier sur une même ligne), sinon le gate rougit ; une ligne qui accepte plus de
constats qu'il n'en reste rougit aussi (tri périmé). Les règles marquées `sans_exception: true`
(`svelte-html-brut`, `dom-html-brut`, `iframe-sans-sandbox`, dans `front.yml`, identique à celui de
kit-fastapi) n'admettent aucune ligne ici. `nosemgrep` est désactivé, un `.semgrepignore` est
refusé, et tout fichier du produit qu'Opengrep n'a pas analysé rougit.

Produit analysé désormais : `src/`, `bin/` et `frontend-todos/src`. `public/` n'est plus dans la
liste : il ne porte que le contrôleur frontal (deux lignes, `src/bootstrap.php` puis
`Http\Front::run`), le `.htaccess` et les fichiers construits de l'îlot, dont la source
(`frontend-todos/src`) est analysée. Premier passage des cinq règles du front sur
`frontend-todos/src` : aucun constat. Les quatre acceptations ci-dessus restent les seules.

`hachage-faible src/Domain/Account/Totp.php` (1) : HMAC-SHA-1 est l'algorithme du TOTP (RFC 6238,
annexe B), le seul que calculent toutes les applications d'authentification. SHA-1 n'y sert pas
d'empreinte résistante aux collisions mais de HMAC sous une clé secrète, usage que les collisions
connues de SHA-1 n'atteignent pas ; c'est aussi le choix de kit-fastapi (ADR-003 §2).

Chaque règle a ses témoins (`harness/sast/temoins/<règle>/`, une ligne marquée `SAST-ROUGE` par
constat attendu, et des lignes muettes) ; `bash harness/sast-autotest.sh` les rejoue, et vérifie que
le gate rougit sur une exception à une règle `sans_exception`, un tri sans raison, un tri périmé,
un `.semgrepignore`, un `nosemgrep`, un fichier non analysé et une règle PHP illisible.

