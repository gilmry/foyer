# ADR — La retouche UX à la fin, l'exploration par le rétrofit : pas de vibe coding en amont

- **Statut** : **décidé par le PO** le 2026-11-29 (foyer#77). Rédaction de l'Architecte Solution, à relire par le PO.
- **Date** : 2026-11-29
- **Périmètre** : [`retouche-ux.md`](retouche-ux.md) (remplace `prototypage-atelier.md`) ; le mode atelier de chaque kit (`kit-actix/atelier/` d'abord, #73 ; kit-fastapi #75 ; kit-php #76) ; `../pilote/signaux.md` ; la phase U des parcours `nouveau` et `release` ; le point d'entrée du rétrofit.
- **Irréversible** : non. C'est une décision de méthode ; elle se révise par un nouvel ADR.

## Contexte

Le 2026-11-28, deux idées du « kit de vibe coding » coexistaient :

- **A** : un squelette jetable (bolt.diy et Supabase dans un Docker Compose), un fichier de domaine imposé, puis un rétrofit pour en faire un produit. C'est ce que décrivaient les decks pour les associés.
- **B** : un atelier dans le kit lui-même (agent dans un terminal web, rechargement à chaud), où l'on vibe code directement dans l'architecture hexagonale. C'est ce qui a été construit dans `kit-actix/atelier/`.

Les deux plaçaient le vibe coding **en amont** du domaine : on découvre par l'écran, on consolide ensuite. Or, dans Foyer, tout part du domaine. Un vibe coding en amont fait l'inverse, et oblige à rattraper le domaine après coup.

## Décision

1. **Pas de vibe coding en amont.** Foyer ne fournit pas d'outil d'exploration.
2. **L'UI émerge du domaine.** Conception BMAD (chercheur UX en phase A), contrat OpenAPI, puis un îlot mobile first construit sur le client généré. Le gate `contrat` garantit qu'elle ne contredit pas le contrat.
3. **La retouche UX vient à la fin**, quand cette UI gêne l'utilisateur. Le mode atelier de chaque kit en est l'outil : rechargement à chaud, voyant, et trois verrous (voyant, fin de tour refusée en rouge, commit refusé en rouge).
4. **Le périmètre de la retouche est l'îlot.** Toucher au contrat, au domaine, à l'application ou aux migrations est un **arbitrage** : l'atelier s'arrête et rédige une demande de changement de domaine, qui repart en conception, devient une story, et passe par `cycle-dev` et par les gates. Le domaine ne change jamais en vibe coding.
5. **Une exploration en amont est un projet existant.** Faite avec n'importe quel outil, elle entre par le **rétrofit complet** : diagnostic, harnais, golden master, extracteur de couches, contrat figé, strangler. Ses dialogues et son journal d'intentions servent à trier règle voulue et comportement accidentel.
6. **Entrée par signal.** Une doléance d'ergonomie (« je n'y arrive pas », pas « c'est faux ») est routée par `../pilote/signaux.md` vers le chercheur UX, avec ce skill et le rôle `frontend-ilots`. Dans les parcours `nouveau` et `release`, la phase **U** est facultative, entre le cycle-dev et la livraison.

## Amendement du 2026-11-29 : la maquette cliquable, avant le back

Décidé par le PO le même jour (« maquette cliquable avec uniquement du frontend » ; « pour la modélisation du domaine on est bon avec le BMAD »). Le vibe coding est réconcilié avec le domaine par **ce qu'il produit** : un îlot, jamais du domaine.

7. **La maquette cliquable est la phase M**, facultative, entre le kit et le cycle-dev. C'est le mode maquette de l'atelier : front seul, l'îlot sur le client généré, le back **simulé depuis le contrat** issu de BMAD et de ses exemples. Le contrat ne change pas dans la maquette : ce qui manque à l'écran est une demande de changement de domaine, avec le même périmètre et les mêmes verrous que la retouche.
8. **L'îlot de la maquette est celui du produit.** Il sert tel quel sur le vrai back ; le gate `contrat` désigne ce qu'un arbitrage oblige à reprendre.

Le point 1 reste vrai : rien ne se vibe code **avant** le domaine. La découverte du besoin reste en phase A ; la maquette la montre à l'utilisateur, elle ne la remplace pas.

## Options écartées

- **A, le squelette jetable suivi d'un rétrofit**, comme porte d'entrée fournie par Foyer. Le rétrofit coûte cher, le golden master copie les bugs, et les règles métier dispersées dans l'interface sont à rapatrier. Celui qui veut explorer ainsi le peut, hors Foyer : il entre ensuite par le rétrofit.
- **B en amont**, le vibe coding dans l'architecture du kit avant que le domaine existe. L'architecture est tenue, mais c'est l'écran qui façonne le domaine, à l'inverse de la méthode.
- **Une maquette sur des données écrites en dur dans l'écran**, sans contrat. Elle va plus vite au premier écran, mais rien ne garantit qu'elle respecte le contrat, et ses données mêlent forme et règles : on retombe sur le squelette jetable.
- **La retouche sans périmètre**, l'agent libre de changer aussi le contrat et le domaine pour satisfaire un écran. Les verrous structurels passeraient (un domaine pur mais faux reste pur), et le domaine dériverait au fil des retouches, sans arbitrage.

## Conséquences

- `skills/prototypage-atelier.md` devient `skills/retouche-ux.md` ; le deck 27 suit. Les renvois (`CLAUDE.md`, `AGENTS.md`, `opencode.json`, la carte, `Boucle-de-retroaction.md`, `tools/atelier/`) sont mis à jour.
- Le point d'entrée « prototype » du rétrofit devient « une exploration », faite ailleurs.
- Le mode atelier de kit-actix gagne un périmètre : un troisième état du voyant, **arbitrage**, quand la retouche touche le contrat ou le domaine ; le hook de fin de tour demande alors la demande de changement de domaine, et le hook `pre-commit` refuse ce commit depuis l'atelier (#73).
- La découverte du besoin se fait au cadrage, en phase A, avec le chercheur UX ; elle ne se fait plus par un prototype d'écran.
- Les decks pour les associés (« kit prototypage », « du prototype au produit ») sont à réécrire dans ce sens.

---

*Décision de méthode tenue par l'Architecte Solution. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
