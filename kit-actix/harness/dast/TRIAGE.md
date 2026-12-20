# Triage du DAST — kit-actix

Le gate est au plancher depuis le 2026-12-20 (nivellement des trois kits, décision du PO ; même
règle que `kit-fastapi` depuis le 2026-12-02), en mode actif contre la cible jetable : il rougit sur
toute règle absente de `acceptes.txt`, sur toute réponse 5xx ou panique de la cible (journal
`réponse 5xx …` posé par `journal_5xx`, `src/http/mod.rs`), et sans rapport. Chaque constat est
corrigé, accepté avec sa raison (ici, et une ligne dans `acceptes.txt`), ou devient une story.

## Premier passage (2026-12-20, ZAP 2.17.1, persistance CQRS)

ZAP actif, 369 s (sous charge), 7 constats sur 5 règles, aucune réponse 5xx.

| Règle de ZAP | Niveau | Nombre | Décision |
|---|---|---|---|
| 10010, cookie sans `HttpOnly` | note | 1 | accepté : c'est `todo_csrf`, le cookie de la double soumission, que la page **doit** lire pour le recopier dans `X-CSRF-Token` (`src/http/auth.rs`, en-tête). Le cookie de session, lui, est `HttpOnly` : vérifié par le gate `e2e` (« cookie de session HttpOnly ») |
| 10104, réponse variable selon le User-Agent | information | 3 | sans objet : aucune réponse du kit ne dépend du User-Agent ; les écarts relevés sont ceux des corps générés |
| 10111, requête d'authentification identifiée | information | 1 | sans objet : ZAP signale qu'il a reconnu `login` |
| 10112, gestion de session identifiée | information | 1 | sans objet : ZAP signale qu'il a reconnu les cookies `todo_session` et `todo_csrf` |
| 40014, XSS persistant, confiance faible | note | 1 | accepté : le libellé est stocké tel quel et servi en JSON (`application/json`, `nosniff`) ; l'échappement est à la charge de l'écran (règle X1, îlot Svelte) |

**Limite de l'acceptation par règle** : `acceptes.txt` accepte une règle, pas un cookie. Si le
cookie de session perdait `HttpOnly`, la règle 10010 resterait acceptée ici ; c'est le gate `e2e`
qui rougirait.

## Preuve que le contrôle voit quelque chose (2026-12-20)

Témoin sur une copie jetable : le libellé interpolé dans l'`INSERT` de l'adaptateur CQRS (injection
SQL posée exprès). DAST actif : règle **40018** « SQL injection may be possible » (niveau erreur),
hors du tri, et **21 réponses 5xx** au journal de la cible ; gate rouge (code 1), 355 s.

Sur la même faille, le fuzz du contrat (Schemathesis, 60 exemples, deux persistances) est resté
vert : il n'a engendré aucun libellé contenant une apostrophe. L'analyse statique la voit (règle
`sql-construit-par-interpolation`). L'actif est donc ici le seul contrôle dynamique qui la voit.

## Limites

Le passage suit le contrat : une route servie mais absente du contrat n'est pas visitée. Un seul
compte : le cloisonnement entre comptes n'est pas l'objet de ce contrôle (gates `unit`,
`integration`, `e2e`). Une seule persistance dans `ci.sh` (CQRS) : la surface HTTP est la même pour
les deux ; `DAST_PERSISTANCE=orm` rejoue sur sea-orm.
