# Triage des survivants du test de mutation — kit-php

Le gate est au plancher depuis le 2026-12-20 (nivellement des kits sur kit-fastapi) : rouge sous
le seuil de `seuil.txt`. Un survivant se trie : tué par un test, ou accepté ici avec sa raison.

## Premier passage (2026-12-20, Infection 0.35.16, PHPUnit 11.5, PCOV)

`src/Domain/` et `src/Application/` : 123 mutants, tous couverts par un test. **77,2 %** au premier
passage (28 survivants), **97,6 %** après les tests ajoutés (3 survivants). Parmi les 25 survivants
tués, cinq tenaient à la sécurité :

- un jeton émis réduit à son préfixe `kit_` (le tirage du générateur retiré) restait vert : le
  double du générateur rend des valeurs distinctes, mais aucun test ne comparait deux jetons
  (`AccountTest::testIssuedTokensCarryTheGeneratedSecret`) ;
- un jeton sans le préfixe du kit, ou de plus de 256 octets, n'était refusé avant la recherche que
  par un test qui ne le stockait pas (`testResolveRefusesForeignOrOversizedTokensBeforeLookup`) ;
- la clé dérivée par HKDF tronquée à 31 octets ou portée à 33 restait verte : un vecteur figé la tient
  (`testFingerprintMatchesAFrozenVector`) ;
- les bornes du courriel et du mot de passe (caractères contre octets, inclusives ou non) n'étaient
  éprouvées que d'un côté (`tests/Unit/AccountRulesTest.php`) ;
- un libellé trop long n'était refusé que par l'entité, qui ne regarde pas la longueur
  (`CreateTodoTest::testCreateOverlongTitleThrowsAndPersistsNothing`).

Trois survivants restent, acceptés :

| Mutant | Fichier | Raison de l'acceptation |
|---|---|---|
| `Throw_` (l'exception « courriel déjà pris » construite sans être levée) | `src/Application/Account/RegisterAccount.php` | défense en profondeur : le port `AccountRepository::add` refuse aussi un courriel pris (index unique en base, `EmailAlreadyUsedException` dans l'adaptateur PDO et dans le double) ; le test du doublon reste vert par cette seconde barrière |
| `DecrementInteger` (décalage par défaut `-1`) | `src/Application/Todo/ListTodos.php` | équivalent : le décalage est ramené à `max(0, …)` deux lignes plus bas |
| `ArrayOneItem` (une seule erreur rendue) | `src/Domain/Todo/TodoRules.php` | équivalent : les règles du libellé (`if` / `elseif`) ne produisent jamais plus d'une erreur |

## Témoin

Le fichier `tests/Unit/AccountRulesTest.php` retiré d'une copie jetable : le score retombe sous le
seuil et le gate rougit.

## Identité déléguée (2026-12-22)

Le code de l'identité déléguée (ADR-005) a d'abord fait tomber le score à **96,2 %** (604 mutants,
23 survivants) : neuf survivants nouveaux, tous tués par `tests/Unit/IdentiteDelegueeTest.php` —
une seconde connexion qui recréait le compte (rattrapé par le repli des retours simultanés, sans
qu'aucun test le voie : la seconde connexion ne tire plus aucun identifiant), les bornes de
l'émetteur, du sujet et du courriel (octets contre caractères, inclusives ou non, `$` du motif),
et l'audience en liste d'un seul élément, qui n'exige pas de partie autorisée. **97,7 %** après
(14 survivants). Les onze autres survivants sont antérieurs à ce changement (second facteur,
protection par personne) et restent à trier.
