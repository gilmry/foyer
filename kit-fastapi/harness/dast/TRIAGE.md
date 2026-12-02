# Triage du DAST — kit-fastapi

Le gate est au plancher depuis le 2026-12-02 (décision du PO), en mode actif : il rougit sur toute
règle absente de `acceptes.txt` et sur toute réponse 5xx de la cible. Chaque constat est corrigé,
accepté avec sa raison (ici, et une ligne dans `acceptes.txt`), ou devient une story. Un constat nouveau, absent d'ici, est à trier.

## Premier passage (2026-12-02, ZAP 2.17.1, adaptateur FastAPI)

| Mode | Durée | Requêtes reçues par la cible | Erreurs 500 | Constats |
|---|---|---|---|---|
| passif | 24 s | 13 | 0 | 2 |
| actif | 214 s | environ 2 800 | 0 | 6 |

| Règle de ZAP | Niveau | Nombre | Décision |
|---|---|---|---|
| 10111, requête d'authentification identifiée | information | 2 | sans objet : ZAP signale qu'il a reconnu `login` et `token` |
| 10104, réponse variable selon le User-Agent (actif) | information | 3 | sans objet : aucune réponse du kit ne dépend du User-Agent ; les écarts relevés sont ceux des corps générés |
| 40014, XSS persistant, confiance faible (actif) | note | 1 | accepté : le libellé est stocké tel quel et servi en JSON (`application/json`, `nosniff`) ; l'échappement est à la charge de l'écran, tenu par le test `test_title_stored_verbatim` et par l'îlot |

Preuve que le contrôle voit quelque chose : l'en-tête `X-Content-Type-Options` retiré exprès fait
apparaître la règle 10021 en mode passif.

## Second adaptateur

Passage passif rejoué sur Starlette le 2026-12-02 : 1 constat informatif, 35 s. Mode actif rejoué sur Starlette le même jour : 5 constats sur les règles déjà triées (10104 ×3, 10111 ×1, 40014 ×1, acceptés pour les mêmes raisons), 0 erreur 5xx sur 2 768 réponses, 246 s.

## Le mode actif apporte-t-il quelque chose ? (essai du 2026-12-02)

Question du PO : activer le mode actif « si c'est bénéfique ». Sur le kit nu, l'actif ne trouvait que
des règles informatives, déjà triées : aucun bénéfice mesuré. Essai : une injection SQL posée exprès
dans l'adaptateur CQRS (le titre interpolé dans l'`INSERT` au lieu d'être passé en paramètre), puis
les quatre contrôles joués sur l'adaptateur FastAPI, et le fichier restauré.

| Contrôle | Voit-il la faille ? | Comment |
|---|---|---|
| Analyse statique | oui | 4ᵉ constat `sql-construit-par-interpolation`, hors du tri : rouge |
| DAST passif | **non** | 2 constats informatifs, les mêmes que sans la faille ; 0 erreur 5xx (28 s) |
| DAST actif | **oui**, et la nomme | règle 40018 « SQL injection may be possible », niveau erreur ; 18 réponses 5xx (215 s) |
| Fuzz du contrat | oui, sans la nommer | 1 erreur 500 sur 804 cas générés (37 s) |

Lecture : le mode actif est le seul contrôle dynamique qui nomme la classe de faille ; le passif ne la
voit pas. L'analyse statique et le fuzz la voient aussi, chacun à sa façon : l'actif est donc une
troisième ligne, pas la seule. Ce qu'il apporte en propre n'est pas mesuré ici : une injection que le
code rattrape sans erreur 500, ou qu'une règle statique ne reconnaît pas (requête construite hors de
`execute`). Décision prise : actif dans `ci.sh`, sur les deux adaptateurs, contre la cible jetable
seulement.

## Limites

Le passage suit le contrat : une route servie mais absente du contrat n'est pas visitée. Un seul
compte : le cloisonnement entre comptes n'est pas l'objet de ce contrôle (voir le gate `e2e`).
