# ADR — Un projet dérivé sait de quel kit il vient, et ce qu'il doit en reprendre

- **Statut** : **proposé, à valider par le superviseur**
- **Date** : 2026-11-29
- **Périmètre** : `pilote/state.template.md`, `pilote/journeys/nouveau-projet.md` (phases B0 et B),
  les trois kits (`socle.txt`, `EVOLUTIONS.md`), `KITS.md`
- **Suite** : #70 (gate du socle, phase K et signaux faits le 2026-11-30 ; reste le rejeu sur un
  projet dérivé réel, et une source qui émette les signaux d'elle-même)

## Contexte

Un projet démarré sur un kit en reçoit une **copie** : la phase B du parcours `nouveau` pose le
squelette du kit dans le dossier du projet, à côté du dépôt Foyer, puis le projet écrit son domaine
par-dessus. Ensuite, les deux vivent séparément.

Les kits continuent pourtant d'évoluer. Entre le 2026-11-14 et le 2026-11-29, ils ont reçu une
vingtaine de commits : des correctifs de sécurité (ports du harnais limités à `127.0.0.1`, empreinte
des jetons en HMAC), des correctifs de déploiement (garde du site chez l'hébergeur), des capacités
nouvelles (comptes, protection par personne) et des ruptures de contrat (API 2.0.0).

Aucun de ces changements n'atteint un projet dérivé, pour trois raisons :

1. **Le registre ne note pas l'origine.** Le parcours dit d'inscrire le kit, mais le gabarit n'a pas
   de champ, et rien ne note la version de Foyer d'où il a été copié. Sans origine, on ne peut pas
   calculer ce qui a changé depuis.
2. **Rien ne sépare ce qui appartient au kit de ce qui appartient au projet.** Un script de
   déploiement générique et un cas d'usage métier sont deux fichiers comme les autres. On ne sait
   donc pas ce qu'on peut remplacer sans risque.
3. **Les évolutions ne sont pas classées.** Un message de commit dit ce qui a changé, pas ce qu'un
   projet dérivé doit en faire : reporter d'urgence, reporter s'il en a besoin, ou préparer une
   rupture.

Les projets dérivés existants le montrent : copiés à des dates différentes, ils ont tous divergé de
leur kit, et aucun ne peut dire lesquels de ses fichiers sont encore ceux du kit.

## Décision

1. **Le registre note l'origine.** Le champ `Kit d'origine` du registre porte le kit, le commit de
   Foyer d'où il a été copié et la date : `kit-fastapi @ 63ccfad (2026-11-29)`. La phase B l'écrit
   au geste 1, au moment de la copie (`git -C <dépôt Foyer> rev-parse --short HEAD`). Une mise à jour
   du kit le réécrit, une fois les gates verts.
   - **Projet existant sans ce champ** : l'origine se reconstitue. On prend la date du premier commit
     du projet, puis le dernier commit de Foyer à cette date
     (`git rev-list -1 --before=<date> origin/main`). On compare ensuite les fichiers du socle à cette
     version pour la confirmer. Le résultat est noté **reconstitué** au registre.
   - Le champ ne porte ni jeton, ni nom de compte, ni chemin local.
2. **Deux zones par kit.**
   - Le **socle** est la liste des fichiers que le projet ne modifie pas. Ils sont remplacés en bloc
     à chaque mise à jour : `socle.txt`, à la racine de chaque kit, un chemin par ligne.
     Il n'y entre que des fichiers déjà indépendants du produit, par exemple les gestes communs
     auprès de l'hébergeur ou le faux hébergeur des répétitions.
   - Le **code du projet** est tout le reste : domaine, cas d'usage, migrations, écrans, gates
     propres. Il appartient au projet. Une évolution du kit n'y arrive que comme une
     **proposition**, que le projet adopte, adapte ou refuse.
   - Un fichier du socle que le projet doit modifier en sort, par ADR du projet. Il devient alors du
     code du projet.
3. **Un journal des évolutions par kit.** `EVOLUTIONS.md`, à la racine de chaque kit, classe chaque
   changement qui compte pour un projet dérivé dans l'une de trois catégories :
   - **correctif de sécurité** : à reporter dans tout projet dérivé, en suivant
     `skills/correctif-securite.md` ;
   - **amélioration facultative** : le projet la reporte s'il en a besoin ;
   - **changement cassant** : il est accompagné de sa **conduite**, c'est-à-dire ce qui casse, ce
     qu'il faut faire avant et après, et comment revenir en arrière.

   Chaque entrée porte la date, le commit ou l'issue, et dit si elle touche le socle ou le code du
   projet. Le journal part dans la copie avec le reste du kit : le projet garde ainsi la trace de la
   version qu'il a reçue, et le diff entre deux journaux donne ce qu'il a manqué.
4. **Une PR qui change un kit met son journal à jour** dans le même commit, si le changement compte
   pour un projet dérivé. C'est la même règle que la roadmap.

## Écarts nommés, et la suite (#70)

- **Le socle est encore étroit.** Les scripts de déploiement (`deployer.sh`, `construire.sh`), la
  répétition locale et les scripts d'images portent encore le nom du produit d'exemple. Un projet
  doit donc les modifier, et ils ne sont pas dans le socle. Les rendre paramétrables (nom du
  produit, de l'image et du binaire lus dans un seul fichier) les y fera entrer.
- ~~Rien ne vérifie le socle.~~ Fait le 2026-11-30 : chaque kit livre `socle.sha256`, l'empreinte
  de ses fichiers de socle ; la règle **K1** de son gate `verify` signale un fichier du socle
  modifié, ou listé sans empreinte. Le projet le rend au kit, ou le sort du socle par ADR (sa ligne
  quitte alors `socle.txt` et `socle.sha256`). Dans le kit, `bash harness/socle.sh --regenerer`
  suit tout changement d'un fichier du socle. Limite nommée : un projet peut régénérer lui-même
  les empreintes ; c'est un signal visible dans son diff, pas un verrou. Les fins de ligne sont
  fixées en LF (`.gitattributes`), pour qu'un poste Windows ne fausse pas les empreintes.
- ~~Il n'y a pas encore de parcours de mise à jour.~~ Écrit le 2026-11-30 : **phase K** de la porte
  `release` (`journeys/planification-release.md`). `pilote/kit-depuis.sh <kit> <origine> [<projet>]`
  calcule l'écart en lecture seule (entrées du journal par catégorie, fichiers du socle changés
  dans le kit, fichiers du socle modifiés par le projet). La phase remplace le socle, traite les
  propositions, s'arrête pour arbitrage sur un changement cassant ou un fichier du socle modifié
  par le projet, et réécrit l'origine une fois les gates verts. Les décisions vont au bloc
  « Reprises du kit » du registre. Pas encore rejouée sur un projet dérivé réel.
- ~~Un correctif de sécurité n'est pas encore un signal.~~ Écrit le 2026-11-30 : le signal
  `correctif-kit` (rang 5) part en `exploitation` · E1bis, sous le mainteneur sécurité, avec
  `correctif-securite` ; `evolution-kit` (rang 7) ouvre la phase K. Le type vient du marqueur de
  l'entrée (🔒, ⚠️, ➕), écrit dans Foyer par les mainteneurs du kit ; le texte de l'entrée ne
  choisit rien. Reste à brancher une source qui l'émette d'elle-même (le cockpit, à chaque
  nouveau commit de Foyer, pour chaque produit de son portefeuille).

## Options écartées

- **Le kit comme dépendance** (paquet, sous-module ou image de base). Un kit est un squelette que le
  projet réécrit, pas une bibliothèque qu'il appelle : le domaine d'exemple est fait pour être
  remplacé. Un sous-module mêlerait les deux zones, et chaque projet serait lié à l'outillage de
  publication du kit.
- **Des étiquettes de version par kit.** Le commit de Foyer suffit à retrouver l'état exact d'un
  kit. Des étiquettes n'auraient de sens qu'avec une publication séparée des kits, que rien ne
  demande aujourd'hui.
- **Recopier le kit entier à chaque mise à jour.** Cette méthode écrase le code du projet. C'est
  exactement ce que la séparation en deux zones évite.
- **Ne rien faire, et laisser chaque projet lire l'historique de Foyer.** L'historique ne dit pas ce
  qui est cassant, ni ce qui est un correctif de sécurité. Un projet n'a pas à le deviner.

## Conséquences

- Un projet créé après cet ADR connaît son origine dès la phase B.
- Un projet existant la reconstitue une fois, sans rien changer à son code.
- Le journal des trois kits est tenu à partir du 2026-11-14, date des premiers commits que des
  projets dérivés n'ont pas reçus.
- `KITS.md` renvoie au journal, et la section « Ajouter un kit » exige `socle.txt` et
  `EVOLUTIONS.md`.

---

*Décision de méthode tenue par l'Architecte Solution. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
