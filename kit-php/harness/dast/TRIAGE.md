# Triage du DAST — kit-php

Le gate est au plancher depuis le 2026-12-20 (nivellement des kits sur kit-fastapi), en mode actif :
il rougit sur toute règle absente de `acceptes.txt` et sur toute réponse 5xx de la cible (comptée par
`harness/cible-router.php`, le serveur intégré de PHP ne journalisant pas les codes). Chaque constat
est corrigé, accepté avec sa raison (ici, et une ligne dans `acceptes.txt`), ou devient une story. Un
constat nouveau, absent d'ici, est à trier.

## Premier passage (2026-12-20, ZAP 2.17.1, cible jetable, persistance cqrs)

| Adaptateur | Durée | Réponses de la cible | Erreurs 5xx | Constats |
|---|---|---|---|---|
| apiplatform | 309 s | 3 253 | 0 | 5 (10104 ×3, 10111 ×2) |
| vanilla | 254 s | 3 216 | 0 | 6 (40018 ×1, 40014 ×1, 10104 ×3, 10111 ×1) |

| Règle de ZAP | Niveau | Décision |
|---|---|---|
| 10111, requête d'authentification identifiée | information | sans objet : ZAP signale qu'il a reconnu `login` et `tokens` |
| 10104, réponse variable selon le User-Agent | information | sans objet : aucune réponse du kit ne dépend du User-Agent ; les écarts relevés sont ceux des corps générés |
| 40014, XSS persistant, confiance faible (vanilla) | note | accepté : le libellé est stocké tel quel et servi en JSON (`application/json`, `nosniff`, SEC-K12) ; l'échappement est à la charge de l'écran (SEC-K34, `tests/Unit/TodoTest.php`) |
| 40018, injection SQL (vanilla, `GET /api/todos?limit=52-2`) | erreur | **corrigé à la cause**, pas accepté (voir ci-dessous) |

**40018 sur vanilla.** Pas d'injection : `limit` n'entre jamais dans le SQL autrement que lié, en
entier. Mais l'adaptateur vanilla remplaçait en silence toute valeur hors contrat (`52-2`, `abc`, `0`,
`500`) par le défaut 50 ; ZAP a lu dans `52-2` et `50` la même page une expression évaluée.
L'adaptateur de référence, lui, refusait ces valeurs en 422 : les deux adaptateurs ne tenaient pas le
même contrat. Correctif : vanilla refuse `limit` hors de « entier de 1 à 100 » en 422, comme
apiplatform (`src/Application.php`), contrôlé par `harness/lib-e2e.sh` sur les deux adaptateurs.
Rejoué : vanilla vert, 6 constats sur les règles triées, 0 erreur 5xx sur 3 240 réponses, 249 s.

Accepter 40018 aurait aveuglé le gate sur la classe même qu'il doit voir : une règle se corrige à sa
cause ou s'accepte avec sa raison, jamais pour faire taire un constat gênant.

## Témoins

Une injection SQL posée exprès sur une copie (l'identifiant interpolé dans le `SELECT` de
`TodoQueries::find` au lieu d'être lié) :

| Adaptateur | Verdict | Ce qui le rougit |
|---|---|---|
| apiplatform | 🔴, 314 s | 50 réponses 5xx ; la règle 40018 n'est pas levée (les erreurs sont génériques, SEC-K13) |
| vanilla | 🔴, 247 s | 183 réponses 5xx ; même constat : seules les règles déjà triées sont levées |

Lecture : sur ce kit, c'est le compte des 5xx qui attrape l'injection, pas la règle nommée ; une
injection que le code rattrape sans 500 passerait. L'analyse statique (`sql-construit-par-interpolation`)
et le fuzz restent les deux autres lignes.

## Limites

Le passage suit le contrat : une route servie mais absente du contrat n'est pas visitée. Un seul
compte : le cloisonnement entre comptes n'est pas l'objet de ce contrôle (voir le gate `e2e`). La
cible est le serveur intégré de PHP : il refuse lui-même QUERY et TRACE (501) et ne dit rien du
frontal de l'hébergement réel (Apache, FastCGI), qui reste à éprouver sur place.
