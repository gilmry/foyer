# ADR — Mutants déclarés : la preuve d'une exigence est un mutant tué, rejoué à chaque fois

- **Statut** : **décidé par le PO** le 2026-12-04, à partir du banc « Foyer contre un outil de vibe coding ». Rédaction de l'Architecte Solution, à relire par le PO.
- **Date** : 2026-12-04
- **Périmètre** : [`cycle-dev.md`](cycle-dev.md) (§ Les gardiens de tags, § Mutants déclarés) ; le gate `mutants` de chaque kit (`kit-fastapi` d'abord ; `kit-actix` et `kit-php` à suivre) ; les personas [AppSec](../personas/appsec.md) et [testing engineer](../personas/testing-engineer.md).
- **Irréversible** : non. C'est une décision de méthode ; elle se révise par un nouvel ADR.

## Contexte

Le skill demandait aux gardiens de vérifier, au bleu, qu'un test rougit quand on casse le code (« *mutation testing*, si outillé »). Rien ne l'outillait : chaque revue cassait le code à la main, dans une copie de travail, puis rétablissait. Mesuré sur le banc de décembre 2026 (onze cycles de revue, 78 stories nées des revues) :

- **76 % des trouvailles sont des trous de preuve** : le code est probablement juste, aucun test ne le démontre. Chacun devenait une story, la file grossissait plus vite qu'elle ne se vidait.
- La preuve faite à la main **n'est pas rejouée** : une revue démontre qu'un test tue une mutation, la revue suivante ne le sait plus, et un refactor peut défaire la preuve sans qu'aucun gate ne le voie.
- Aucun défaut réel actif sur le code déjà relu pendant trois cycles, alors que les revues continuaient à produire environ sept stories par cycle.

La littérature va dans le même sens : un score de mutation global surestime la couverture de sécurité (SecMutBench) ; l'outil de Meta (ACH) tire ses mutants d'une préoccupation **écrite** plutôt que de tout le code.

## Décision

1. **Un catalogue de mutants déclarés** vit dans le dépôt (`tests/mutants/catalogue.toml`). Chaque mutant nomme ce qu'il protège : une exigence `SEC-xxx`, ou une règle suivie du domaine (`R-…`). Il casse **une** règle, de la façon dont l'exigence le dit (garde absente, propriétaire ignoré, borne décalée…), et désigne les **fichiers** de test qui doivent le tuer. Cinq au plus par exigence : le catalogue est **contrôlé**, pas généré.
2. **Un gate `mutants`, bloquant**, l'applique sur une copie du dépôt (jamais l'arbre de travail) et rejoue ces tests. Il compare le verdict à la déclaration, comme un cliquet : `attendu = "tué"` par défaut, ou `attendu = "survivant"` avec la story qui le suit. Il est rouge quand la réalité diffère de la déclaration, dans un sens ou dans l'autre, quand un mutant ne s'applique plus (orphelin), et quand une sélection n'est pas verte sur le code intact. Un mutant ne compte pour tué que si pytest sort en échec d'assertion, pas en erreur de collecte.
3. **Le gate est testé** (`mutants-autotest.sh`) : un gate qui peut passer au vert à tort ne prouve rien.
4. **Les gardiens écrivent des mutants au lieu de stories de preuve.** Au bleu, un gardien qui doute d'un test ajoute un mutant. S'il est tué, la preuve est acquise et rejouée à chaque CI, sans revue. S'il survit, il est déclaré survivant avec sa story, et la story rend le mutant tué : le gate rougit alors pour qu'on mette la ligne à jour.
5. **Une exigence SEC est tenue** quand un test la cite **et** qu'au moins un de ses mutants est tué.
6. **Une story ne fait que ré-ancrer un mutant** (`fichier`, `avant`) quand le code bouge. Supprimer un mutant ou changer ce qu'il casse passe par la revue du gardien.
7. **Le score global (mutmut, cosmic-ray) reste indicatif**, jamais bloquant.

## Conséquences

- Le travail des revues devient cumulatif : chaque preuve faite une fois est rejouée ensuite, et une régression de preuve devient un gate rouge.
- La file des stories de revue ne contient plus que des défauts réels et des survivants : un trou de preuve fermé par un mutant tué ne produit pas de story.
- Le gate coûte un lancement de tests par mutant. Sur un projet de soixante stories, la suite unitaire entière coûte deux minutes ; un fichier ciblé, quelques secondes. Le catalogue sélectionne des fichiers ; `MUTANTS_BASE` ne joue que les mutants des fichiers changés.
- Le premier catalogue d'un projet en cours se peuple exigence par exigence, par l'AppSec, sur les `SEC-xxx` déjà fabriquées.

## Ce qui reste ouvert

- Les mutants d'une règle portée par l'intégration (PostgreSQL) : le gate ne joue aujourd'hui que des tests sans base.
- L'outillage dans `kit-actix` (Rust) et `kit-php`.
- La mesure de l'effet : coût par preuve comparé à une passe de revue, et trous retrouvés par les mutants contre ceux trouvés par les gardiens (banc de décembre 2026).
