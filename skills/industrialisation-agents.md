# Skill — Industrialiser la fabrication : un agent, une machine, un module

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué à la **fabrication en parallèle**. L'outil qui objective est double : la sortie gardée de chaque agent (`preuve-d-essai.md`) et le relevé de ce qu'il a coûté. Tenu par le persona [chef de fabrication](../personas/chef-de-fabrication.md). Le **plan** (vagues, dépendances, barrières) vient de `../pilote/roles/pilotage.md` et du [chef de projet](../personas/chef-de-projet.md) ; le chiffrage, de `abaque-cout-capacite.md`. Ce skill dit comment **faire tourner** le plan. Il ne dépend ni d'un hébergeur, ni d'un outil d'agent.*

## Pourquoi : un petit poste

Compiler un seul projet occupait déjà un portable à 4 cœurs physiques et 8 Go de mémoire. Deux projets se marchaient dessus. Première réponse : un verrou, et chacun attend son tour. Le poste respirait, mais le travail redevenait une file, et ajouter un agent n'ajoutait qu'un agent qui attend.

Le goulot n'était pas l'intelligence, c'était l'établi. D'où l'idée : le poste **pilote**, des machines louées à l'heure **travaillent**, et on les rend le soir.

## Le principe

| Un | Pourquoi |
|---|---|
| **un module** | une frontière et un contrat écrits : l'agent sait où s'arrêter |
| **un agent** | un objectif, un brief, un rapport |
| **une copie de travail**, une branche | deux agents n'écrivent jamais dans le même fichier |
| **une machine louée** | ses calculs, ses pannes et ses ports n'appartiennent qu'à lui |
| **un relecteur différent** | celui qui construit ne se donne pas son propre vert |

La boucle de l'agent peut tourner sur le poste. Ce qui part sur la machine louée, c'est tout ce qui pèse ou qui casse : compilation, tests, bases, clusters, pannes provoquées.

## Quand paralléliser, quand s'abstenir

- **Oui** : les modules se parlent par un contrat déjà écrit ; chaque travail a une preuve que l'on peut jouer seul ; quelqu'un a le temps de relire.
- **Non** : le contrat bouge encore ; deux travaux touchent le même fichier ; la suite dépend d'une décision humaine. Dans ces cas un agent de plus ajoute de l'attente et des conflits.

## La séquence

1. **Écrire le contrat** entre les modules, avant les agents.
2. **Découper** : un agent par module, avec la liste de ce qu'il ne touche pas.
3. **Louer** par une recette versionnée, jamais à la main. Chaque location et chaque restitution laisse une ligne : quand, quoi, prix à l'heure.
4. **Briefer** : objectif, copie de travail, machine, interdits, preuve attendue, format du rapport. Un agent neuf ne sait que ce que dit son brief.
5. **Fabriquer** en rouge, vert, bleu, sur la machine.
6. **Relire** par un autre agent, puis par une personne pour ce qui engage.
7. **Réunir** les branches une par une, gates rejoués après chaque réunion.
8. **Rendre** la machine dès que les preuves sont rapatriées.
9. **Compter** : machines, jetons, essais, rouges. Recaler l'abaque.

## Les règles

- **Le poste ne calcule pas.** Le brief ne suffit pas à l'obtenir : regarder la charge et les processus du poste à chaque point d'étape, et déplacer ce qui y tourne.
- **Chaque geste vérifie sur quelle machine il est** avant de changer quoi que ce soit.
- **Données fictives et secrets jetables** sur une machine louée pour un essai. Jamais une donnée réelle.
- **Un agent ne fusionne pas, ne met pas en production, ne signe pas.** Les garde-fous posés sur l'agent principal ne couvrent pas forcément ses sous-agents : voir `enforcement.md`.
- **Une coupure annule l'essai en cours.** On le rejoue, on ne le compte pas.
- **Un plafond d'agents**, fixé par ce qu'une personne peut relire, pas par ce que le budget permet.
- **Une machine jetable n'a pas de souvenirs** : ce qui n'est pas dans la recette ou dans les preuves est perdu, et c'est voulu.

## Ce que cela a coûté, mesuré

Relevé du 29 décembre 2026, sur un chantier d'infrastructure. Un exemple daté, à recaler chez vous.

| Mesure | Valeur |
|---|---|
| Durée observée, du 28 décembre 16 h au 29 à 7 h 30 | 15 heures |
| Agents employés, présents en moyenne | 24, et 4 à 5 à la fois |
| Travail cumulé des agents, attentes courtes comprises | 68 heures |
| Machines louées à l'heure, adresses publiques comprises, du 1er au 29 décembre | 5,41 € HT |
| Jetons des agents et du pilote sur trois jours, **au tarif public** | environ 630 $ |
| Essais consignés, dont rouges | 109, dont 38 |
| Essais passés du rouge au vert | 26 |

- **La machine est presque gratuite, l'intelligence ne l'est pas.** Les machines pèsent environ un centième des jetons. Une machine à 4 cœurs et 8 Go coûte 0,30 € pour huit heures : économiser une machine en faisant attendre un agent est un mauvais calcul.
- **Le premier poste des jetons est la mémoire de travail**, écrite et relue à chaque tour, pas le texte produit. Des briefs courts et des agents qui finissent coûtent moins que des agents qui traînent.
- **Un abonnement change la facture, pas l'ordre de grandeur.** Compter au tarif public permet de comparer deux façons de faire.
- **Pas de facteur d'accélération annoncé** : personne n'a refait le même travail à la file pour comparer.

## Ce que cela rapporte

- **Du temps de calendrier** : des essais d'une heure tournent ensemble au lieu de faire la queue.
- **Des pannes vraies** : on coupe, on détruit et on refait une machine sans craindre pour son poste.
- **De la reproductibilité** : une machine qu'on jette chaque jour oblige à écrire la recette. Le suivant repart de la recette, pas des souvenirs du précédent.
- **Des rouges qui servent** : plus d'un essai sur trois a échoué, sur des machines à quelques centimes, avant toute mise en production.

## Ce que cela change pour une architecture modulaire

La frontière d'un module sert deux fois : elle isole le code, et elle isole le travail. Un domaine pur, des ports, un contrat d'API écrit d'abord : c'est ce qui permet à deux agents d'avancer sans se parler. **On peut ajouter autant d'agents que l'on a de modules aux frontières nettes**, pas davantage.

Ce qui ne se multiplie pas : écrire les contrats, décider, relire, réunir. Quand cette part devient le goulot, il faut une personne de plus ou un découpage plus net, pas un agent de plus.

## Anti-patterns

- Louer avant d'avoir découpé.
- Compter les agents lancés au lieu des preuves relues.
- Laisser une machine allumée « au cas où ».
- Donner deux modules à un agent parce qu'il est disponible.
