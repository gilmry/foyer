# ADR — Le pentester par brique, le chasseur de failles sur l'ensemble, jamais en production

- **Statut** : **proposé**. Le PO a fixé trois points le 2026-12-22 : le pentester agit dans le cycle de **chaque brique** ; le chasseur passe **juste avant la mise en production**, sur toutes les briques assemblées du backend ; et **rien sur la production**, une fausse production éphémère à la place. Le reste est rédigé par l'Architecte Solution, à relire par le PO.
- **Date** : 2026-12-22
- **Périmètre** : [`chasse-aux-failles.md`](chasse-aux-failles.md) ; le persona [chasseur de failles](../personas/chasseur-de-failles.md) ; la phase C (pentester) et la **phase R** (chasseur) des parcours `nouveau` et `release`.
- **Irréversible** : non.

## Contexte

Le [pentester](../personas/pentester.md) existait avec son skill, et la passe sécurité de BMAD (phase D) lui fait écrire ses scénarios. Mais aucune phase ne les lui faisait **jouer** : `../pilote/README.md` le notait « hors parcours ». Ajouter un persona derrière lui sans corriger cela aurait donné deux personas que rien ne déclenche.

Les gestes du chasseur et du pentester sont en grande partie les mêmes. Deux choses diffèrent. L'**objet** : une brique pour l'un, l'assemblage pour l'autre. Et ce qu'ils **savent** : le pentester connaît le contrat et le modèle de menaces, le chasseur ne connaît que l'adresse.

## Décision

1. **Le pentester, par brique.** Il écrit ses scénarios en phase D de la conception de la brique, et les joue à la fin de son cycle-dev (phase C), sur sa cible jetable.
2. **Le chasseur, une fois, sur l'ensemble.** Une **phase R, réfuter**, juste avant la livraison d'un produit exposé : à la première mise en production, puis à chaque release qui touche une frontière de confiance. Sinon, la phase est sans objet et le registre le dit.
3. **Jamais la production**, sans exception. La chasse se fait sur une fausse production éphémère : toutes les briques assemblées, le vrai script de déploiement, des données fictives, aucune sortie, détruite après.
4. **Le chasseur est aveugle** : agent neuf, dossier vide, mandat d'une page. Ses rapports et ceux du pentester ne se rencontrent qu'au tri.
5. **Le tri revient à l'AppSec**, qui rejoue chaque rapport sur une cible neuve.
6. **Gate review, pas gate bloquant** : le verdict n'est pas déterministe. Un no-go recommandé est un arbitrage, l'humain décide.

## Options écartées

- **Chasser sur la production après la mise en ligne.** C'est là qu'est la surface réelle, mais des utilisateurs et un hébergeur tiers en subiraient les effets. Écarté par le PO.
- **Le pentester et le chasseur à la suite, tous deux avant la livraison.** Le pentester trouverait tard des failles propres à une brique, quand elles coûtent le plus cher à corriger.
- **Élargir le persona du pentester.** Moins de fichiers, mais le même agent ne peut pas à la fois connaître le modèle de menaces et l'ignorer.
- **Ouvrir un vrai programme de bug bounty.** Autre sujet : des chercheurs externes, des primes, un cadre juridique. La divulgation coordonnée du plan de gestion des vulnérabilités reste la porte d'entrée des tiers.

## Conséquences

- La livraison d'un produit exposé n'est plus déclenchée par les seuls gates verts quand une frontière de confiance a bougé : la phase R passe avant.
- La surface réelle en ligne (sous-domaines, configuration de l'hébergeur) reste hors de portée. C'est un angle mort accepté et écrit.
- Des outils manquent dans les kits (`chasse-aux-failles.md`, § Ce qui est outillé).

## Ce qui n'est pas prouvé

Aucune chasse n'a encore été jouée. **Critère de révision proposé** : au premier produit qui la traverse, compter les failles confirmées que le pentester n'avait pas vues. Aucune : le persona est retiré, ou son mandat revu.
