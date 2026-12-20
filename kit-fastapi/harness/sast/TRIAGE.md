# Triage du SAST — kit-fastapi

Le gate est au plancher depuis le 2026-12-02 (décision du PO) : il rougit sur tout constat absent de
`acceptes.txt`. Chaque constat est corrigé, accepté avec sa raison (ici, et une ligne dans
`acceptes.txt`), ou devient une story. Ce fichier garde les constats **acceptés**, pour qu'ils ne soient pas rejugés à
chaque passage. Un constat nouveau, absent d'ici, est à trier.

## Premier passage (2026-12-02, Opengrep v2.1.0, 7 règles locales)

Six constats. Trois venaient d'une règle trop large (`comparaison-de-secret-non-constante` prenait
une clause `where` de SQLAlchemy et un type de jeton pour des comparaisons de secrets) : la règle a
été resserrée, ils ne sortent plus. Trois restent, acceptés :

| Règle | Fichier | Raison de l'acceptation |
|---|---|---|
| `sql-construit-par-interpolation` | `app/adapter/identity/cqrs_identity_store.py` (`_one`) | l'interpolation porte sur un **nom de colonne** fourni par deux appelants internes (`id`, `email`), jamais par la requête ; la valeur passe en paramètre |
| `sql-construit-par-interpolation` | `app/adapter/todo/cqrs_todo_repository.py` (`find`) | interpolation de la constante de module `_COLUMNS` ; valeurs en paramètres |
| `sql-construit-par-interpolation` | `app/adapter/todo/cqrs_todo_repository.py` (`find_all`) | idem |

Ces trois acceptations tiennent tant que ce qui est interpolé reste une constante du module. La
règle reste active : une quatrième occurrence sera à trier.

## Échec fermé et règles du front (2026-12-20)

Le verdict est `harness/sast_verdict.py`. Une ligne d'`acceptes.txt` doit avoir sa raison ici (le
nom de la règle et le chemin du fichier sur une même ligne), sinon le gate rougit ; une ligne qui
accepte plus de constats qu'il n'en reste rougit aussi (tri périmé). Les règles marquées
`sans_exception: true` (`svelte-html-brut`, `dom-html-brut`, `iframe-sans-sandbox`, dans
`front.yml`) n'admettent aucune ligne ici. Premier passage des cinq règles du front sur
`frontend-todos/src` : aucun constat.
