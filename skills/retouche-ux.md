# Skill — Maquette et retouche UX (l'écran, une fois le domaine posé)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, placé **après** le cycle de fabrication, quand une UI existe. L'outil qui objective est double : l'**utilisateur réel devant l'écran** dit ce qui gêne ; les **gates du kit**, rejoués à chaque sauvegarde, disent que la retouche n'a rien cassé. Le comment exécutable est le mode atelier de chaque kit (`kit-actix/atelier/` d'abord). Décision : [`ADR-retouche-ux.md`](ADR-retouche-ux.md).*

---

## Le principe : le domaine d'abord, l'écran ensuite, la retouche à la fin

Dans Foyer, tout part du domaine. Le métier est modélisé en conception (BMAD, avec le chercheur UX en phase A), le contrat OpenAPI en découle, et l'UI **émerge** du domaine : un îlot mobile first, construit sur le client généré depuis le contrat. Le gate `contrat` garantit qu'elle ne le contredit pas.

Cette UI est juste, mais elle peut gêner : un ordre d'écrans qui ne suit pas le travail réel, un libellé que personne ne comprend, une action trop loin du doigt. La retouche UX corrige **cela**, et seulement cela : le domaine ne change pas en retouchant un écran.

Le vibe coding a sa place, **après** le domaine : dans l'îlot, jamais dans le contrat ni dans le domaine. Il sert deux moments, avec le même atelier, le même périmètre et les mêmes verrous :

| Moment | Back | Pour quoi |
|---|---|---|
| **M · Maquette cliquable**, avant le back | **simulé depuis le contrat** et ses exemples | voir et faire essayer l'écran avant de construire le back |
| **U · Retouche UX**, à la fin | réel | corriger un écran qui gêne l'utilisateur |

Il n'y a pas de vibe coding **en amont** du domaine. Une exploration avant le domaine, faite avec n'importe quel outil, est un **projet existant** : elle entre par le rétrofit (`migration-projet-existant.md`, § Point d'entrée : une exploration), avec le diagnostic, le golden master, l'extracteur de couches et le strangler.

## Le périmètre : libre dans l'îlot, arbitré à la frontière du domaine

| La retouche touche | Effet |
|---|---|
| l'îlot : composants, styles, libellés, ordre et enchaînement des écrans, accessibilité | **libre** : rechargement à chaud, voyant vert, commit |
| le contrat (`openapi/`), le domaine, l'application, les migrations | **arbitrage** : la retouche révèle un besoin de domaine |

À la frontière, on ne code pas : on **rédige une demande de changement de domaine**, avec :

- la phrase de l'utilisateur, dans ses mots ;
- l'écran et le parcours en cause ;
- le changement de contrat pressenti (un champ, une règle, un cas d'usage) ;
- ce que la retouche a déjà essayé dans l'îlot, et pourquoi cela ne suffit pas.

Cette demande repart en conception : le Product Manager et l'Architecte BMAD l'arbitrent, elle devient une story « Agent IA Ready », puis passe par `cycle-dev` (rouge, vert, bleu) et par tous les gates. **Le domaine change toujours par le chemin normal.**

## La maquette : front seul, sur le contrat simulé

Le contrat sort de la conception BMAD : c'est là que le domaine se modélise. La maquette le prend tel quel et le simule (Prism dans kit-actix) : chaque réponse est un **exemple du contrat**, écrit en conception avec des données fictives ; un chemin absent répond 404, un corps invalide reçoit l'erreur que le contrat déclare. L'îlot est construit sur le **client généré**, comme en production.

- **L'écran ne montre que ce que le contrat offre.** S'il lui manque un champ, une règle, un cas d'usage, c'est une demande de changement de domaine, comme pour la retouche : elle repart en BMAD.
- **Aucune règle métier dans l'écran.** Il n'y a pas de back où la cacher ; une règle que l'écran voudrait calculer est une demande.
- **Ce qui est fait reste.** L'îlot de la maquette est l'îlot du produit : quand le vrai back remplace la simulation, les écrans servent tels quels, et le gate `contrat` désigne ceux à reprendre si l'arbitrage a changé le contrat. Pas de rétrofit.
- **Sans état, par construction** : une création ne s'ajoute pas à la liste. La maquette montre des écrans et des enchaînements, pas une persistance.
- **Léger** : ni base, ni back, ni compilation ; un atelier de maquette tient sur un poste modeste.

## L'atelier : un mode de chaque kit

| Pièce | Rôle |
|---|---|
| **Agent** (Claude Code ou OpenCode dans un terminal web) | retouche l'îlot à la demande de la personne |
| **Front** (Vite) | rechargement à chaud : la retouche apparaît sans recharger la page |
| **Back** (sous surveillance : `cargo watch`, `uvicorn --reload`, cache de Symfony vidé à la sauvegarde) | en retouche : reste disponible, l'îlot parle à la vraie API |
| **API simulée** (Prism, depuis le contrat) | en maquette : remplace la base et le back |
| **Voyant** | rejoue les gates structurels du kit à chaque sauvegarde |
| **Page de pilotage** | terminal, application aux formats mobile, tablette et bureau, journaux, voyant |
| **Mandataire sortant** (liste blanche) | seule sortie de l'agent vers internet : fournisseur du modèle et registres |

Construit dans les trois kits (`kit-*/atelier/`, gate `atelier` de chacun). La maquette sur API
simulée et le panneau du pilote n'existent encore que dans kit-actix.

## Trois verrous, pas une consigne

Un fichier de règles (`AGENTS.md`, pointé par `CLAUDE.md`) dit la loi des couches et le périmètre. Mais c'est un **outil** qui objective :

1. **Le voyant** rejoue les gates structurels (sens des dépendances entre couches, un test par cas d'usage) à chaque sauvegarde ; un rouge se voit tout de suite.
2. **L'agent ne termine pas son tour en rouge** (hook de fin de tour du harnais) ; après quelques refus, l'humain tranche.
3. **Rien ne se committe en rouge** (hook `pre-commit`) ; la CI et la phase L rejouent les mêmes gates.

Hors garantie, et nommé : la qualité de la retouche elle-même. Un écran conforme aux gates peut rester mauvais ; c'est l'utilisateur, revu en fin de retouche, qui le dit.

## Garde-fous — la grille de veto

- **Altérité** — **données fictives uniquement** : les prompts partent chez le fournisseur du modèle. Aucune donnée réelle d'utilisateur ne touche l'atelier. L'utilisateur réel regarde l'écran ; il ne donne pas ses données.
- **Réversibilité** — l'atelier ne livre rien : la mise en ligne passe par les gates et la phase L du pilote. Chaque retouche est un commit, donc défaisable.
- **Le jeton de l'agent est le point faible.** Qui prend la main sur le conteneur peut utiliser le compte du modèle. D'où :
  - les ports liés à `127.0.0.1`, et devant tout accès distant un reverse proxy HTTPS avec une vraie authentification ;
  - ne monter que le workspace : ni socket Docker, ni clés SSH, ni dossier personnel ;
  - un utilisateur non root, `cap_drop: ALL`, `no-new-privileges` ;
  - le **secret chiffré dans le dépôt** (SOPS et age), déchiffré au lancement et présent en clair **seulement en mémoire** ; la clé age gardée à part, hors de tout export ;
  - le réseau sortant de l'agent limité aux domaines nécessaires (fournisseur du modèle, registres de paquets), pour borner une exfiltration : l'agent sur un réseau interne, un mandataire à liste blanche comme seule sortie (fait dans les trois kits, `atelier/sortant/`), et non une simple variable `HTTPS_PROXY` qu'un outil peut ignorer ;
  - à défaut d'un compte personnel, une clé d'API dédiée, plafonnée et révocable.
- **Partager l'atelier** avec d'autres personnes sur son propre abonnement : vérifier d'abord les conditions du fournisseur du modèle.

## Quand on y entre, quand on en sort

- **Entrée** : une doléance d'ergonomie (le testeur exploratoire, le support, un utilisateur : « je n'y arrive pas », pas « c'est faux »), routée par `../pilote/signaux.md` vers le chercheur UX ; ou, en fin de cycle-dev, la revue de l'écran par un utilisateur réel. Dans les parcours `nouveau` et `release`, c'est la phase **U**, facultative, entre le cycle-dev et la livraison. La maquette est la phase **M**, facultative, entre le kit et le cycle-dev, quand le contrat existe et que l'écran gagne à être vu avant le back.
- **Sortie** : l'utilisateur revoit l'écran retouché ; les retouches de l'îlot sont commitées, gates verts ; les demandes de changement de domaine sont au backlog. La phase L livre.

## Coût

Peu de wall-clock par retouche, c'est le but. Le coût d'un vrai changement de domaine n'est pas caché dans l'atelier : il apparaît, arbitré et chiffré, dans le backlog.

---

*Registre guidance ; l'atelier n'est jamais un environnement de production. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
