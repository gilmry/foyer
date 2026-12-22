# Skill — Test d'intrusion web (la boucle de réfutation, outillée)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué à **chaque story** d'un produit exposé, au sixième temps de son cycle. L'outil qui objective est un **mandataire d'interception avec son scanner** (OWASP ZAP, retenu sous surveillance par `../tools/gates/ADR-outillage.md`), puis la main du [pentester](../personas/pentester.md) pour ce qu'aucun outil ne juge. Il compose `gates.md` (le DAST est une exigence de jalon) et `cycle-dev.md` (le backlog commun).*

---

## Le trou qu'il ferme

Les tests du cycle prouvent ce que l'équipe a pensé à écrire. Un test d'intrusion cherche ce qu'elle **n'a pas pensé** : une page servie que personne n'a déclarée, un paramètre que personne n'a borné, une réponse qui en dit trop. C'est une tentative de réfutation : ne rien trouver est un résultat provisoire, borné par le périmètre et le temps, jamais une garantie.

*Sa place.* Il se joue **story par story**, après la revue des gardiens au bleu (`cycle-dev.md`), et se borne à ce que la story ajoute ou change. Ce qui naît de l'assemblage des briques relève de la [chasse aux failles](chasse-aux-failles.md), à l'intégration.

## Avant tout : le cadrage

Sans **périmètre écrit** et **autorisation écrite** du responsable du système, un test d'intrusion est une intrusion. Le périmètre est aussi une notion de l'outil : on y inscrit les adresses que l'on a le droit de viser, et l'outil ne sort pas de cette liste.

**La cible par défaut est jetable** : le service du projet, démarré par le harnais sur un réseau interne, avec sa propre base. Un hébergement infogéré appartient à un tiers (altérité) : on n'y lance ni analyse active ni découverte par liste de mots sans son accord écrit.

## Deux gestes à ne pas confondre

| | Force brute | Fuzz |
|---|---|---|
| But | deviner **une** valeur précise (mot de passe, clé) | provoquer un comportement **inattendu** |
| Méthode | épuiser les combinaisons | injecter des entrées variées, inattendues |
| Résultat | la valeur trouvée | une page cachée, une validation absente, une erreur |
| Défense qu'il éprouve | la limite d'essais, le verrouillage | la validation des entrées, la gestion d'erreur |

Ce skill parle surtout du second. Le premier se teste aussi, contre la limite d'essais du produit, et jamais contre des comptes réels.

## La séquence

### 1. Cartographier : savoir ce qui est servi

On ne teste que ce que l'on a vu. Trois sources, à croiser :

- **Le contrat.** L'outil importe l'OpenAPI et appelle chaque opération. C'est exhaustif pour l'API déclarée, et aveugle à tout le reste.
- **L'araignée.** Elle part d'une page, suit les liens et construit l'arbre du site. Sa variante pilotée par un navigateur suit aussi les requêtes émises par le JavaScript après le chargement ; elle est plus lente et trouve ce que la première manque.
- **La découverte par liste de mots.** On marque un **emplacement** dans une requête (un segment de chemin, un paramètre), on lui associe une **charge** (une liste de noms de répertoires et de fichiers connus), on applique un **traitement** si la valeur doit être encodée, et on règle le rythme. Elle trouve ce qu'aucun lien ne montre : une sauvegarde, un dossier d'administration, un fichier de configuration.

*Choisir sa liste.* La liste fait le résultat. Une liste générale et courte d'abord, une liste de répertoires plus longue ensuite, la plus grosse seulement si le périmètre et le temps le permettent. Elle se choisit selon la pile visée, se combine, et se **complète de ce que l'on sait de la cible** (mots du métier, noms vus dans le contrat ou les pages). Une suite de nombres est une liste : c'est celle des identifiants. Les listes viennent de collections tenues par la communauté ; leur version figure au rapport.

*Régler le passage.* Extensions à ajouter à chaque mot (selon la pile) ; profondeur de la récursion dans les répertoires trouvés ; suivi ou non des redirections ; **méthodes HTTP** (une route qui refuse en lecture peut accepter en écriture : les essayer toutes) ; en-têtes et cookie de session pour passer derrière l'identification ; passage par le mandataire d'interception pour garder chaque requête ; nombre de fils. Le débit se règle sur ce que la cible supporte : un passage qui la fait tomber est un déni de service, pas un test.

*Lire le résultat d'une découverte.* Le code de réponse d'abord (un 200 parmi des 404). Puis la **taille** du corps : une page différente des autres a une taille différente, même sous le même code. Puis le **temps** de réponse, qui trahit un traitement côté serveur.

*Parcours en profondeur ou en largeur.* Avec deux emplacements (un compte et un mot de passe, par exemple), la profondeur épuise la liste sur le premier avant de passer au suivant ; la largeur essaie chaque mot partout avant de passer au mot suivant. La largeur reste sous une limite d'essais par compte, que la profondeur déclenche : c'est une raison de plus pour qu'une telle limite existe, et pour la tester.

### 1 bis. Éprouver les paramètres et leurs valeurs

Une fois les pages connues, on passe à ce qu'elles **reçoivent**. Un paramètre est une variable que l'appelant choisit : dans l'adresse après le `?` (lecture, filtre, recherche : visible de tous, journalisé), ou dans le corps de la requête (formulaire encodé, envoi en plusieurs parties avec fichier, JSON). Le corps n'est pas plus sûr que l'adresse : il est seulement moins visible. Tout ce que l'appelant envoie est hostile jusqu'à preuve du contraire.

Le geste, dans cet ordre :

1. **Sonder à la main** d'abord : la requête sans le paramètre, puis avec une valeur quelconque. La réponse dit souvent ce qui est attendu (« paramètre manquant », « valeur invalide ») : c'est déjà une divulgation à noter.
2. **Fixer la réponse de référence** : celle d'une valeur refusée (code, taille, nombre de lignes et de mots).
3. **Automatiser** : la même requête, la valeur remplacée par chaque mot d'une liste, dans l'adresse ou dans le corps selon le cas, avec le bon type de contenu.
4. **Filtrer** : masquer ce qui ressemble à la référence, ne garder que ce qui s'en écarte. Sans filtre, le résultat est illisible.
5. **Confirmer à la main** la valeur qui ressort, en rejouant la requête seule.

Ce que l'on cherche : un identifiant modifié qui rend l'objet d'un autre compte, un paramètre non documenté qui ouvre une fonction, une valeur qui provoque une erreur 500 ou qui revient telle quelle dans la page. Dans un produit réel rien ne signale la bonne valeur : c'est l'**écart à la référence** qui parle, pas le code 200.

### 1 ter. Filtrer : rendre le résultat lisible

Une liste de quelques milliers de mots rend quelques milliers de réponses, presque toutes identiques. Le tri se fait par l'outil, pas à l'œil. Tous les outils de liste de mots offrent les mêmes axes, sous des noms différents :

| Axe | Garder (liste blanche) | Écarter (liste noire) | Sert à |
|---|---|---|---|
| Code de réponse | seulement ces codes | tout sauf ces codes | retirer le bruit des 404 ; isoler les redirections ou les 403 |
| Taille du corps | cette taille ou cette plage | cette taille ou cette plage | écarter la page d'erreur type ; retrouver un fichier de taille connue |
| Nombre de mots, de lignes | ce compte | ce compte | écarter un message d'erreur dont la taille varie avec la valeur renvoyée, mais pas la forme |
| Contenu (expression régulière) | le corps contient | le corps contient | écarter « accès refusé » ; chercher « admin » |
| Temps de réponse | plus lent que | — | repérer un traitement côté serveur, une injection à délai |
| Ressemblance à une page | — | proche de cette page | écarter les variantes d'une même page d'erreur |
| Périmètre de la requête | — | ne pas visiter ces chemins | tenir hors du passage ce que le cadrage exclut |

Trois règles de lecture :

- **Connaître le filtre par défaut de son outil.** Certains masquent d'eux-mêmes les 404 et ne montrent qu'une liste de codes ; un code hors de cette liste ne s'affichera jamais. Ce qui n'apparaît pas n'est pas « absent » : il est peut-être filtré.
- **Filtrer sur la référence, pas sur l'espoir.** On écarte ce qui ressemble à la réponse de refus mesurée à l'étape précédente (son code, sa taille, son compte de mots). Ne garder que les 200 fait manquer un 403, un 500 ou une redirection, qui sont souvent la trouvaille.
- **Quand le serveur répond 200 à tout**, le code ne dit rien : on filtre sur la taille, les mots ou le contenu. Quand la valeur envoyée revient dans la réponse, la taille varie : on filtre sur le compte de mots ou de lignes.

Les filtres appliqués figurent au rapport : ils bornent ce qui a été vu, comme le périmètre.

*Rapport avec le fuzz du contrat.* `run-fuzz.sh` génère des valeurs depuis le **schéma** déclaré : il prouve que les paramètres connus tiennent. La liste de mots cherche les paramètres et les valeurs que le schéma **ne déclare pas**. Sur un service dont la désérialisation est stricte, un champ inconnu est refusé : ce refus se vérifie, il ne se suppose pas.

### 1 quater. Selon le style de l'API

- **REST** (ressources, méthodes HTTP, JSON le plus souvent) : essayer toutes les méthodes sur chaque ressource ; types et formats inattendus dans chaque champ ; lire les messages d'erreur pour ce qu'ils divulguent ; identification et droits sur chaque opération ; limite de débit ; autres représentations que celle attendue.
- **SOAP** (XML, décrit par un WSDL) : partir du WSDL comme on part du contrat ; entrées hors schéma ; injection XML ; en-têtes SOAP ; configuration de la sécurité des messages ; chiffrement du transport ; contenu des messages de faute.
- **GraphQL** (un seul point d'entrée, le client choisit la forme de la réponse) : profondeur et complexité des requêtes, qui épuisent le serveur ; types et arguments inattendus ; alias et lots, qui contournent une limite de débit ; introspection ouverte en production ; droits vérifiés **par champ**, pas seulement à l'entrée ; mutations, qui écrivent.

Les kits Foyer servent du REST décrit par OpenAPI : le fuzz du contrat et le cloisonnement énuméré couvrent une part de la première ligne. Un projet qui expose SOAP ou GraphQL l'écrit dans son modèle de menaces, avec ses propres exigences.

### 1 quinquies. Une API ne se cartographie pas comme un site

Un site sert des pages à un navigateur, et l'araignée en suit les liens. Une API sert des données à un programme : personne ne clique, aucun lien ne mène d'une opération à l'autre. On ne cherche donc pas des répertoires et des fichiers, mais des **opérations et leurs paramètres**, dans le format que l'API attend. Le point de départ est sa description (OpenAPI, WSDL, introspection), en sachant qu'une description ne dit que ce que l'on a voulu déclarer : une opération interne, en chantier, ou cachée « par discrétion » est servie sans y figurer. La découverte par liste de mots s'applique donc aussi aux **noms d'opérations**, et un code 405 est une trouvaille : la route existe, sous une autre méthode.

Trois façons de faire varier une requête d'API :

- **Les paramètres** : valeurs de l'adresse, en-têtes, champs du corps. C'est là que se trouvent l'injection, le script renvoyé, la valeur trafiquée.
- **Le format** : la structure, l'encodage, le type du document envoyé (JSON ou XML mal formé, imbrication profonde, caractères spéciaux, champ du mauvais type). C'est là que casse l'analyseur.
- **La séquence** : l'ordre, la répétition et la simultanéité des appels. C'est là que se trouvent les conditions de course, l'étape sautée, l'objet d'autrui atteint par un identifiant.

Ce que l'on cherche en priorité, dans les termes de l'OWASP API : l'autorisation au niveau de l'**objet** (l'identifiant d'un autre), au niveau de la **fonction** (l'opération d'un autre rôle), et la requête que le serveur émet pour le compte de l'appelant vers une adresse que celui-ci choisit (SSRF).

*Dans le kit.* Le fuzz du contrat couvre les paramètres et une part du format ; les tests de propriétés du cloisonnement couvrent la séquence au niveau des cas d'usage ; le cloisonnement énuméré couvre l'objet d'autrui, opération par opération ; un test vérifie que toute route servie sous `/api` est au contrat. Les opérations cachées d'un service **déployé** restent à chercher à la main.

### 2. Analyse passive : lire sans attaquer

Chaque réponse vue pendant la cartographie est lue par l'outil : en-têtes de sécurité absents, cookie sans attribut, information divulguée. Aucune requête n'est ajoutée. C'est sans risque pour la cible, et c'est le mode par défaut du harnais.

### 3. Analyse active : attaquer ce qui a été vu

L'outil rejoue chaque page et chaque paramètre de l'arbre avec des charges d'attaque (injection, traversée de chemin, script). C'est long, et cela **écrit** dans la cible : seulement contre la cible jetable.

### 4. Ce que l'outil ne juge pas

La logique métier reste à la main : étapes contournées, objet d'un autre compte, montant manipulé, conditions de course, failles mineures qui s'enchaînent. Le pentester rejoue d'abord les scénarios d'abus du modèle de menaces, puis les exigences que l'AppSec n'a pas pu automatiser.

#### L'objet d'autrui (BOLA, ou IDOR ; CWE-639)

C'est la première faille des API, et aucun scanner ne la voit : la requête est valide, l'appelant est identifié, seul l'objet n'est pas le sien. L'opération vérifie **qui** appelle, et parfois son **rôle**, mais pas que l'objet demandé lui **appartient** : la clé qui désigne l'objet est choisie par l'appelant.

Le geste, avec un compte fourni pour le test :

1. **S'identifier**, puis lire ce que le compte est : son identifiant, son organisation, ses rôles (les opérations « utilisateur courant » le disent).
2. **Relever les opérations à identifiant** auxquelles ce rôle a droit. Un rôle qui autorise l'opération n'autorise pas tous les objets.
3. **Regarder la forme de la clé.** Un entier qui se suit s'énumère ; un identifiant aléatoire ne se devine pas, mais il fuit ailleurs (une liste, un lien, un journal) : ce n'est pas un contrôle d'accès.
4. **Demander un objet qui n'est pas le sien** et comparer le propriétaire rendu au sien. Avec deux comptes de test, l'objet de l'un demandé par l'autre : c'est la preuve la plus propre.
5. **Borner la preuve.** Deux ou trois objets établissent la faille et son caractère énumérable ; la boucle qui aspire tout n'ajoute rien à la preuve et traite des données de tiers.

*La correction* est dans le code, pas dans la clé : chaque lecture et chaque écriture compare le propriétaire de l'objet à l'identité de l'appelant, au plus près de la donnée, et répond comme pour un objet inexistant.

*Dans le kit.* Chaque requête du dépôt porte le propriétaire, et un objet d'autrui est introuvable. Deux contrôles le tiennent : le cloisonnement énuméré depuis le contrat (couche HTTP, toute opération à identifiant) et le gate `integration` (persistance réelle). Le pentester cherche ce qu'ils ne couvrent pas : un objet atteint **à travers** un autre (le rapport d'une organisation, la pièce jointe d'un document), un identifiant passé dans le corps ou dans un filtre plutôt que dans le chemin, un rôle transversal.

### 5. Trier et restituer

Une alerte, comme une ligne qui ressort d'une liste de mots, est une **hypothèse** : beaucoup sont de fausses alertes. Valider sert à quatre choses : confirmer, mesurer l'impact, savoir reproduire, tenir une preuve.

La validation se fait à la main, en trois temps : **rejouer** la requête seule (l'outil garde celle qui a déclenché l'alerte) ; **lire** la réponse en entier, en-têtes compris ; **exploiter** seulement si c'est nécessaire pour établir l'impact, dans le cadre de l'autorisation, et contre la cible jetable de préférence.

*La preuve minimale.* On prouve que la faille existe, on ne s'en sert pas. Pour une injection SQL, faire rendre la version du serveur, pas une table. Pour un fichier exposé (une sauvegarde, un export), demander **les en-têtes seulement** : le type et la taille du contenu établissent qu'un fichier non vide est servi, sans que son contenu ne soit jamais téléchargé. Une donnée personnelle lue pendant un test est une donnée personnelle traitée : ce que l'on n'a pas lu n'a pas à être protégé, déclaré, ni effacé. Les alertes hautes sont regardées en premier, parce qu'elles mènent le plus souvent à une compromission directe ; toutes sont rapportées. Le rapport porte le périmètre et ses limites en tête, et pour chaque trouvaille les étapes de reproduction et une preuve minimale non destructive.

### 6. Refermer la boucle

Chaque trouvaille confirmée devient une story `@security` du backlog commun, et son exigence entre au modèle de menaces : un test empêche son retour. Chaque correction est re-testée.

## Ce qui est outillé, et ce qui ne l'est pas

| Geste | Dans le harnais de kit-fastapi | Sinon |
|---|---|---|
| Import du contrat, analyse passive | `bash harness/run-dast.sh` | — |
| Araignée | non : le passage suit le contrat, une page servie hors contrat n'est pas visitée | à la main, par le pentester |
| Analyse active | `DAST_MODE=actif bash harness/run-dast.sh`, cible jetable | — |
| Requêtes générées depuis le contrat, sans erreur 500 | `bash harness/run-fuzz.sh` | — |
| Araignée pilotée par un navigateur | non | à la main, par le pentester |
| Découverte par liste de mots | non | à la main, par le pentester ; quatre chemins sensibles sont tenus par le gate `e2e` |
| Paramètres et valeurs hors schéma, par liste de mots | non | à la main, par le pentester, avec un outil de liste de mots en ligne de commande (`ffuf`, `gobuster`, `wenum`, `feroxbuster` : aucun n'est retenu par `ADR-outillage.md`, à y inscrire avec licence et version avant d'entrer dans un harnais) |
| Logique métier | le cloisonnement, énuméré depuis le contrat | le reste à la main |

## Registre

Le DAST est au **plancher** dans `kit-fastapi` depuis le 2026-12-02 (`gates.md`, second motif d'entrée : revue humaine faible) : en actif contre la cible jetable, rouge sur une règle absente du tri versionné ou sur une erreur 5xx. Le test d'intrusion entier est une **gate review** : le pentester recommande, l'humain décide.

## Condition de sortie

Périmètre et autorisation écrits ; cartographie croisée (contrat, araignée, découverte) ; paramètres éprouvés contre une réponse de référence, filtres déclarés ; alertes triées une à une, chacune confirmée à la main par une preuve minimale, écartée avec sa raison, ou devenue une story ; rapport rendu à l'arbitre de promotion.

## Coût

Quelques minutes pour le passage outillé. Le test à la main se compte en jours et se borne par le cadrage : c'est le périmètre, pas l'outil, qui dit quand on s'arrête.
