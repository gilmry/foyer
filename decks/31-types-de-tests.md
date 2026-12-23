---
titre: Tous les tests de Foyer, et ce que chacun prouve
resume: Du scénario BDD au test de mutation, chaque type de test répond à une question précise. Pour chacun, la théorie, à quoi il sert, ce qu'on obtient, sa place dans la pipeline et son intérêt sur le long terme.
sources: skills/cycle-dev.md, skills/gates.md, skills/contrat-api.md, skills/documentation-vivante.md, skills/migration-projet-existant.md, pilote/roles/gardien-de-tags.md, pilote/gates/README.md, kit-fastapi/AGENTS.md, kit-fastapi/EVOLUTIONS.md, kit-fastapi/harness/mutation/TRIAGE.md, kit-fastapi/harness/sast/TRIAGE.md, skills/test-intrusion-web.md, kit-fastapi/docs/modele-de-menaces.md, kit-fastapi/harness/dast/TRIAGE.md
---
# Tous les tests de Foyer

Un test n'est pas une formalité : c'est l'**outil externe** qui dit si le résultat est bon, à la place du jugement de celui qui a écrit le code.

Chaque type répond à **une question**. Aucun ne répond à toutes.

---
## Deux registres, à ne pas confondre

| | Bloquant | Rapport de jalon |
|---|---|---|
| Qui tranche | la CI, sans exception | l'humain, en gate review |
| Ce que ça produit | un build rouge | un rapport à trier |
| Exemples | tests du cycle, contrat, architecture, secrets ; SAST, DAST, mutation, fuzz | lint, SCA |

Un gate est **une commande** avec un code de sortie, la même en local et en CI.

SAST, DAST, mutation et fuzz sont montés au bloquant : quand le code est généré et peu relu, personne ne trie un rapport. Ce qui est accepté vit dans un fichier du dépôt ; tout le reste rougit.

---
## Le cycle rouge, vert, bleu

- **Théorie** : on écrit le test **avant** le code. S'il échoue d'abord, le critère est falsifiable.
- **À quoi ça sert** : fixer l'intention de la story avant de produire.
- **Ce qu'on obtient** : une suite verte qui est la première évaluation, faite par un outil.
- **Dans la pipeline** : une story égale un tour ; pas de code sans test rouge avant.
- **Sur le long terme** : chaque story laisse ses tests, qui protègent les suivantes.

---
## BDD : le comportement, en langue du métier

- **Théorie** : un scénario « étant donné, quand, alors » décrit un besoin, pas une technique.
- **À quoi ça sert** : relier le critère d'acceptation de la story à ce qui est exécuté.
- **Ce qu'on obtient** : des scénarios que le PO peut relire et contester.
- **Dans la pipeline** : écrit en premier au rouge, joué par le gate `unit`+`bdd`.
- **Sur le long terme** : la spécification ne dérive pas du code, puisqu'elle s'exécute.

---
## TDD : le test unitaire du domaine

- **Théorie** : une règle, un test, sans base ni réseau, sur des doubles en mémoire.
- **À quoi ça sert** : prouver chaque règle du domaine et chaque cas d'usage, isolément.
- **Ce qu'on obtient** : un retour en quelques secondes (kit-fastapi : 89 tests en 6 s).
- **Dans la pipeline** : second temps du rouge ; rejoué à chaque modification.
- **Sur le long terme** : on peut refactorer sans peur, la suite dit tout de suite ce qui casse.

---
## Quatre classes, sans en sauter

| Classe | Ce qu'elle couvre | Gardien |
|---|---|---|
| `@happy` | le chemin nominal | le PO |
| `@negative` | les entrées invalides, les échecs attendus | testing engineer |
| `@edge` | les bornes : vide, maximum, concurrence | testing engineer |
| `@security` | abus, injection, autorisation | architecte sécurité, AppSec |

Sans cette grille, un agent écrit surtout des cas nominaux.

---
## Les gardiens de tags

- **Théorie** : celui qui écrit les tests ne juge pas seul ses propres tests.
- **À quoi ça sert** : éviter une suite verte qui ne prouve rien.
- **Ce qu'on obtient** : un verdict par classe, `OK` ou `RENVOI AU ROUGE`.
- **Dans la pipeline** : deux revues, à la fin du rouge puis au bleu, par un agent à contexte neuf.
- **Sur le long terme** : toute trouvaille devient une story avec sa classe ; un bug trouvé une fois devient un test.

---
## Tests de propriétés

- **Théorie** : au lieu d'exemples choisis, on énonce une propriété vraie pour **toute** entrée ; l'outil génère les entrées.
- **À quoi ça sert** : tenir un invariant au-delà des cas auxquels on a pensé.
- **Ce qu'on obtient** : treize propriétés, 100 exemples chacune, +3,5 s.
- **Dans la pipeline** : dans le gate `unit`, profil déterministe, mêmes exemples partout.
- **Sur le long terme** : une règle nouvelle reçoit sa propriété, pas seulement ses exemples.

Mesuré : quatre règles cassées exprès étaient déjà vues par les tests existants. Le gain est la généralité.

---
## Tests d'intégration

- **Théorie** : les adaptateurs sont joués contre la vraie base, pas contre un double.
- **À quoi ça sert** : vérifier le SQL, les migrations et le cloisonnement en base.
- **Ce qu'on obtient** : la preuve que les deux persistances (CQRS et ORM) tiennent le même port.
- **Dans la pipeline** : complétés au bleu ; gate `integration`, bloquant.
- **Sur le long terme** : changer d'adaptateur ou migrer le schéma reste une opération vérifiée.

---
## Test de contrat

- **Théorie** : l'API est un contrat versionné ; le serveur et le client en sont dérivés.
- **À quoi ça sert** : empêcher que le client et le serveur divergent en silence.
- **Ce qu'on obtient** : un gate rouge dès que le client généré n'est plus à jour.
- **Dans la pipeline** : gate `contrat`, bloquant.
- **Sur le long terme** : un écran ne casse pas parce qu'une route a changé sans prévenir.

---
## E2E : le parcours de référence

- **Théorie** : le service réel, démarré comme en production, rejoué de bout en bout.
- **À quoi ça sert** : vérifier que l'ensemble marche, identité et cloisonnement compris.
- **Ce qu'on obtient** : un parcours vert ou rouge, sur chaque adaptateur HTTP.
- **Dans la pipeline** : posé au bleu, au fil de l'eau ; gate `e2e`, bloquant.
- **Sur le long terme** : le même parcours sert de smoke après chaque déploiement.

---
## Preuve de valeur et régression visuelle

- **Théorie** : le même parcours, lu deux autres fois : en cadence pour un humain, et en image pour l'apparence.
- **À quoi ça sert** : montrer à quoi ça ressemble, et voir qu'un écran a changé.
- **Ce qu'on obtient** : une galerie avec captures et vidéo ; des images de référence comparées.
- **Dans la pipeline** : `doc-vivante` ne bloque pas ; `visuel` bloque.
- **Sur le long terme** : la documentation ne ment pas, elle est rejouée.

---
## Tests d'architecture et invariants

- **Théorie** : la structure est une règle testable : le domaine ne dépend de rien.
- **À quoi ça sert** : empêcher qu'une modification fasse fuiter la base ou HTTP dans le domaine.
- **Ce qu'on obtient** : gates `architecture` et `verify`, avec un cliquet sur les écarts hérités.
- **Dans la pipeline** : bloquants, en quelques secondes.
- **Sur le long terme** : l'architecture tient après cent stories écrites par des agents.

---
## Test de mutation : les tests testent-ils ?

- **Théorie** : on casse le code exprès, une modification à la fois. Si aucun test ne rougit, le mutant survit.
- **À quoi ça sert** : mesurer ce que la couverture ne dit pas.
- **Ce qu'on obtient** : 374 mutants, 74,5 % tués au premier passage, 83,8 % après quinze tests.
- **Dans la pipeline** : bloquant, dans la CI : rouge si le score passe sous son seuil (83 %).
- **Sur le long terme** : chaque survivant est tué ou accepté avec sa raison ; le score est une mesure, pas un objectif.

---
## Ce que la mutation a trouvé

- La validation du cas d'usage « créer » pouvait disparaître : un libellé trop long passait.
- L'empreinte pouvait ignorer la valeur sans qu'un test rougisse.
- Un compte verrouillé pouvait verrouiller tous les autres.
- Un jeton restait valide à l'instant exact de son échéance.

Sur les 59 survivants restants, 47 sont des textes de messages.

---
## Fuzz du contrat

- **Théorie** : un outil génère des requêtes valides et invalides à partir du contrat OpenAPI.
- **À quoi ça sert** : tenir « aucune erreur 500 déclenchable par l'appelant ».
- **Ce qu'on obtient** : 858 cas par adaptateur HTTP, aucune erreur 500, en 75 s.
- **Dans la pipeline** : bloquant, dans la CI ; réseau interne et base jetable.
- **Sur le long terme** : une route ajoutée au contrat est fuzzée sans rien écrire.

Prouvé : une validation retirée exprès fait apparaître une erreur 500.

---
## Analyse dynamique (DAST)

- **Théorie** : on observe et on attaque l'application **en marche**, de l'extérieur, sans lire son code.
- **À quoi ça sert** : voir ce que le code ne montre pas, un en-tête absent, une réponse qui en dit trop.
- **Ce qu'on obtient** : passif en 24 s, 2 constats informatifs ; actif en 214 s, 6 constats triés, aucune erreur 500.
- **Dans la pipeline** : bloquant, en actif, contre une cible jetable seulement, réseau interne ; rouge sur une règle non triée ou une erreur 5xx.
- **Sur le long terme** : chaque constat est trié une fois, avec sa raison, et ne revient pas en discussion.

Prouvé : un en-tête retiré exprès fait apparaître l'alerte. Une injection SQL posée exprès : le passif ne la voit pas, l'actif la nomme.

---
## Test d'intrusion : chercher ce qu'on n'a pas pensé

- **Théorie** : une tentative de réfutation. Ne rien trouver est provisoire, borné par le périmètre et le temps.
- **À quoi ça sert** : la page non déclarée, le paramètre hors schéma, la logique métier qu'aucun outil ne juge.
- **Ce qu'on obtient** : une cartographie croisée, des alertes confirmées une à une, un rapport qui dit ses limites.
- **Dans la pipeline** : gate review au sixième temps de chaque story ; le pentester recommande, l'humain décide.
- **Sur le long terme** : chaque faille confirmée devient une story et un test qui empêche son retour.

Sans périmètre et autorisation écrits, un test d'intrusion est une intrusion.

---
## Cloisonnement énuméré depuis le contrat

- **Théorie** : les routes ne sont pas listées dans le test, elles sont **lues dans le contrat**.
- **À quoi ça sert** : l'objet d'un autre compte doit rendre exactement la réponse d'un objet inexistant.
- **Ce qu'on obtient** : chaque opération éprouvée à deux comptes, sur les deux adaptateurs HTTP, en 1 s.
- **Dans la pipeline** : bloquant, dans le gate `unit` ; il échoue tant qu'il ne sait pas éprouver une route.
- **Sur le long terme** : une route ajoutée demain est éprouvée à la couche HTTP sans y penser.

Prouvé : une route factice sans contrôle de propriétaire rougit. Limite : la persistance réelle reste tenue par l'intégration, route par route.

---
## Analyse statique

- **Théorie** : on lit le code sans l'exécuter, à la recherche de motifs dangereux.
- **À quoi ça sert** : repérer du SQL construit par interpolation, un hachage faible, un secret comparé sans temps constant.
- **Ce qu'on obtient** : un rapport SARIF en 2 s ; six constats au premier passage, trois acceptés avec leur raison.
- **Dans la pipeline** : bloquant. Un constat accepté s'écrit dans un fichier du dépôt, avec sa raison : l'accepter se voit dans le diff.
- **Sur le long terme** : les règles locales grandissent avec les trouvailles du projet.

---
## Le plancher : ce qui ne se rattrape pas

- **Théorie** : un contrôle bloque s'il est objectivable **et** si ne pas le faire maintenant perd l'information.
- **À quoi ça sert** : secrets, SBOM, fichier de retour de migration.
- **Ce qu'on obtient** : un build rouge, sans discussion.
- **Dans la pipeline** : en premier, avant même les tests dans un rétrofit.
- **Sur le long terme** : court à dessein ; c'est ce qui le rend crédible.

---
## Tracer `SEC-xxx` jusqu'au test

- **Théorie** : une exigence de sécurité qui ne se retrouve dans aucun test est un souhait.
- **À quoi ça sert** : relier le modèle de menaces de la conception au code.
- **Ce qu'on obtient** : une matrice exigence → fichier et ligne ; rouge si une exigence n'a pas de test.
- **Sur le kit** : 27 exigences écrites depuis ses décisions ; 26 citées par un test, 1 tenue par l'analyse statique.
- **Dans la pipeline** : gate `trace-sec` au vert ; l'AppSec vérifie au bleu que le test rougit.
- **Sur le long terme** : on peut répondre, preuve à l'appui, à « où est tenue cette exigence ? ».

Limite : le gate prouve qu'un renvoi existe, pas que le test vaut quelque chose.

---
## Tests de caractérisation

- **Théorie** : sur du code existant, on fige le comportement **actuel**, bugs compris.
- **À quoi ça sert** : servir de filet avant d'extraire une seule ligne de métier.
- **Ce qu'on obtient** : la preuve que la migration ne change pas le comportement externe.
- **Dans la pipeline** : phase 1 du rétrofit, condition de sortie.
- **Sur le long terme** : l'ancien et le nouveau coexistent jusqu'à preuve d'équivalence.

---
## Et la non-régression ?

Il n'y a pas de famille de tests à part : **la pyramide est la non-régression**, à trois conditions.

- Elle est **rejouée en entier** à chaque modification.
- Un test ne change pas en même temps que le code **sans relecture** : les gardiens.
- Les tests **vérifient vraiment** : la mutation le mesure.

S'y ajoutent le test qui reproduit un bug corrigé, et la caractérisation du code existant.

---
## Ce qui n'est pas encore là

- **Test d'intrusion** : la méthode est écrite ; la découverte par liste de mots n'est pas dans un harnais.
- Les tests de propriétés ne sont que dans **kit-fastapi** ; mutation, fuzz, DAST et SAST sont dans les trois kits.
- Le rôle des gardiens dans le pilote est écrit, pas encore joué sur un projet.
