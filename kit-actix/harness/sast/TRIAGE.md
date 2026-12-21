# Triage du SAST — kit-actix

Le gate est au plancher depuis le 2026-12-20 (nivellement des trois kits sur la sécurité outillée,
décision du PO ; même règle que `kit-fastapi` depuis le 2026-12-02) : il rougit sur tout constat
absent de `acceptes.txt`. Chaque constat est corrigé, accepté avec sa raison (ici, et une ligne dans
`acceptes.txt`), ou devient une story. Ce fichier garde les constats **acceptés**, pour qu'ils ne
soient pas rejugés à chaque passage. Un constat nouveau, absent d'ici, est à trier.

## Premier passage (2026-12-20, Opengrep v2.1.0, 9 règles locales pour Rust, `src/`)

Sept constats, tous acceptés :

| Règle | Fichier | Raison de l'acceptation |
|---|---|---|
| `sql-construit-par-interpolation` ×4 | `src/adapter/identity.rs` (`find_by_index`, `find`, recherche par sujet OIDC, parcours par lot) | `format!` n'interpole que la constante de module `COLONNES` ; toutes les valeurs passent par `.bind(…)` |
| `bloc-unsafe` | `src/domain/chiffrement.rs` (effacement de la clé) | `std::ptr::write_volatile` sur un octet possédé, pour que l'effacement d'une clé en mémoire ne soit pas retiré par l'optimiseur ; aucun pointeur reçu de l'extérieur |
| `panique-dans-la-couche-http` | `src/http/contrat.rs` (`spec`) | sérialisation d'un spec construit à la compilation ; ne dépend d'aucune entrée de l'appelant |
| `panique-dans-la-couche-http` | `src/http/mesure.rs` | invariant de montage : ces routes ne sont enregistrées que si le module de mesure existe |

Ces acceptations tiennent tant que ce qui est interpolé reste une constante du module. Les règles
restent actives : une occurrence de plus sera à trier.

## Preuve que le contrôle voit quelque chose (2026-12-20)

Sur une copie jetable du kit, le libellé interpolé dans l'`INSERT` de l'adaptateur CQRS
(`sqlx::query(&format!(… '{}' …, titre))` au lieu de `.bind`) : 8ᵉ constat
`sql-construit-par-interpolation`, hors du tri, gate rouge (code 1).

## Limites

Règles syntaxiques : une requête construite par `String::push_str` ou passée par une fonction
intermédiaire n'est pas vue. `cargo audit` (RustSec) reste un rapport de jalon
(`tools/gates/ADR-outillage.md`) ; le SCA de Trivy est joué par le gate `plancher`.

## Front et verdict commun (2026-12-21)

Le produit analysé comprend `frontend-todos/src` (`front.yml`, commun aux trois kits) et le verdict
est `harness/sast_verdict.py`, commun aux trois kits (échec fermé). Premier passage : un constat
`fetch-hors-transport` sur `frontend-todos/src/generated/api.ts`, le mot `fetch` d'un commentaire du
client généré. **Corrigé**, pas accepté : le commentaire est reformulé dans
`frontend-todos/scripts/gen-api.mjs` et le client régénéré. Les sept constats Rust restent les seuls
acceptés.
