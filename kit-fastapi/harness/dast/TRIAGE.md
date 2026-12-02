# Triage du DAST — kit-fastapi

Le rapport est un jalon : il ne bloque rien. Chaque constat est corrigé, accepté avec sa raison, ou
devient une story. Un constat nouveau, absent d'ici, est à trier.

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

## Limites

Le passage suit le contrat : une route servie mais absente du contrat n'est pas visitée. Un seul
compte : le cloisonnement entre comptes n'est pas l'objet de ce contrôle (voir le gate `e2e`).
