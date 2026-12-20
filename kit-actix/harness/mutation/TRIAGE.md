# Triage des mutants survivants — kit-actix

Le gate est au plancher depuis le 2026-12-20 (nivellement des trois kits, décision du PO ; même règle
que kit-fastapi depuis le 2026-12-02) : il rougit quand le score passe sous `seuil.txt`, quand la
passe de référence est rouge, sans mutant jugé, ou sans rapport. Le seuil est un garde-fou, pas un
objectif : un score se gonfle par des tests qui n'affirment rien d'utile, c'est au gardien de tags
de le voir. Chaque survivant est tué par un test, ou accepté ici avec sa raison
(`harness/rapports/mutation/survivants.txt` les liste).

## Périmètre borné

Le périmètre complet (`src/domain/**` et `src/application/**`, 334 mutants) a dépassé 90 minutes
sans finir sur la machine de mesure (poste partagé et chargé, un mutant à la fois, chaque mutant
recompilé). Le gate joue donc par défaut **`src/application/mod.rs`** : les cas d'usage Todo et le
cloisonnement par propriétaire (SEC-K10, SEC-K11). Le reste se joue au jalon :

    MUTATION_FICHIERS='src/domain/** src/application/**' bash harness/run-mutation.sh

Le domaine sensible hors de ce périmètre (verrou d'identité, bornes, leurre, propriétaire) est tenu
au plancher par les **mutants déclarés** (gate `mutants`, `tests/mutants/catalogue.toml`).

## Mesure (2026-12-20, cargo-mutants 27.1.0, `src/application/mod.rs`, tests sans base)

| Passage | Mutants | Tués | Survivants | Non compilables | Score | Durée |
|---|---|---|---|---|---|---|
| Premier | 16 | 7 | 1 | 8 | 87,5 % | 11 min (compilation de référence à froid) |
| Après le test ajouté | 16 | 8 | 0 | 8 | 100 % | 125 s (compilation incrémentale) |

Les huit non compilables remplacent un retour par `Default::default()` (les types du domaine n'ont
pas de valeur par défaut) : ils ne sont pas jugés.

## Ce que le premier passage a montré (test ajouté)

- `owned` nettoie l'identifiant renvoyé dans l'erreur « introuvable » (caractères de contrôle
  retirés) ; le filtre pouvait être inversé sans qu'un test rougisse. `impossible_ids_are_not_found`
  vérifie désormais que l'identifiant cité ne contient plus l'octet NUL.

Sur le périmètre complet, la passe interrompue avait déjà relevé des survivants à trier au jalon
(accesseurs de dates de `Todo`, message de `RepoError`, `TodoProtege::delete`, bornes de durée de
`application/protection.rs`, comparaison d'échéance dans `ResolveIdentity`).

## Survivants acceptés

Aucun.

## Preuve que le contrôle voit quelque chose (2026-12-20)

Témoin : le même périmètre jugé par les seuls tests de la bibliothèque (`MUTATION_TESTS=--lib`,
sans `tests/application.rs`) : 0 tué, 8 survivants, score 0 %, gate rouge (code 1), 203 s.
