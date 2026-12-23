# ADR — Le pentester à chaque story, le chasseur de failles à l'intégration, jamais en production

- **Statut** : **proposé**. Le PO a fixé trois points le 2026-12-22 : le pentester est le **sixième temps du cycle de chaque story** (rouge, gardiens, vert, bleu, gardiens, pentester) ; le chasseur intervient à l'**intégration de toutes les briques** du backend, avant la mise en production ; et **rien sur la production**, une fausse production éphémère à la place. Le reste est rédigé par l'Architecte Solution, à relire par le PO.
- **Date** : 2026-12-22
- **Périmètre** : [`chasse-aux-failles.md`](chasse-aux-failles.md) ; le persona [chasseur de failles](../personas/chasseur-de-failles.md) ; la phase C (pentester) et la **phase R** (chasseur) des parcours `nouveau` et `release`.
- **Irréversible** : non.

## Contexte

Le [pentester](../personas/pentester.md) existait avec son skill, et la passe sécurité de BMAD (phase D) lui fait écrire ses scénarios. Mais aucune phase ne les lui faisait **jouer** : `../pilote/README.md` le notait « hors parcours ». Ajouter un persona derrière lui sans corriger cela aurait donné deux personas que rien ne déclenche.

Les gestes du chasseur et du pentester sont en grande partie les mêmes. Deux choses diffèrent. L'**objet** : une story pour l'un, l'assemblage pour l'autre. Et ce qu'ils **savent** : le pentester connaît le contrat et le modèle de menaces, le chasseur ne connaît que l'adresse.

## Décision

1. **Le pentester, sixième temps de chaque story.** Ses scénarios sont écrits en conception (passe sécurité) ; il attaque ce que la story ajoute ou change, sur la cible jetable. Une faille confirmée la renvoie au rouge. Sans surface exposée touchée : « sans objet », avec la raison.
2. **Le chasseur, à l'intégration.** Une **phase R, réfuter**, à chaque fois que l'intégration d'un parcours `nouveau` ou `release` rassemble toutes les briques d'un produit exposé, avant de livrer. Un redéploiement ou un correctif d'exploitation n'intègre pas de brique : il n'est pas concerné. Produit non exposé : phase sans objet, et le registre le dit.
3. **Jamais la production**, sans exception. La chasse se fait sur une fausse production éphémère : toutes les briques assemblées, le vrai script de déploiement, des données fictives, aucune sortie, détruite après.
4. **Le chasseur est aveugle** : agent neuf, dossier vide, mandat d'une page. Ses rapports et ceux du pentester ne se rencontrent qu'au tri.
5. **Le tri revient à l'AppSec**, qui rejoue chaque rapport sur une cible neuve.
6. **Gate review, pas gate bloquant** : le verdict n'est pas déterministe. Un no-go recommandé est un arbitrage, l'humain décide.

## Options écartées

- **Chasser sur la production après la mise en ligne.** C'est là qu'est la surface réelle, mais des utilisateurs et un hébergeur tiers en subiraient les effets. Écarté par le PO.
- **Le pentester et le chasseur à la suite, tous deux avant la livraison.** Le pentester trouverait tard des failles propres à une story, quand elles coûtent le plus cher à corriger.
- **Élargir le persona du pentester.** Moins de fichiers, mais le même agent ne peut pas à la fois connaître le modèle de menaces et l'ignorer.
- **Ouvrir un vrai programme de bug bounty.** Autre sujet : des chercheurs externes, des primes, un cadre juridique. La divulgation coordonnée du plan de gestion des vulnérabilités reste la porte d'entrée des tiers.

## Conséquences

- La livraison d'un produit exposé n'est plus déclenchée par les seuls gates verts : la phase R passe avant.
- Chaque story qui touche une surface exposée coûte un passage de plus. À mesurer sur les premières stories.
- La surface réelle en ligne (sous-domaines, configuration de l'hébergeur) reste hors de portée. C'est un angle mort accepté et écrit.
- Des outils manquent dans les kits (`chasse-aux-failles.md`, § Ce qui est outillé).

## Ce qui n'est pas prouvé

Aucune chasse n'a encore été jouée. **Critère de révision proposé** : au premier produit qui la traverse, compter les failles confirmées que le pentester n'avait pas vues. Aucune : le persona est retiré, ou son mandat revu.
