---
titre: Le mode d'emploi du pilote, pour qui conduit un projet
resume: Quoi taper, quoi préparer une fois pour la mise en ligne, et quand le pilote s'arrête ; ce qui est prouvé et ce qui ne l'est pas.
sources: pilote/MODE-D-EMPLOI.md, pilote/arbitrage.md, pilote/roles/deployeur-heberge.md
---
# Le mode d'emploi du pilote

Du premier message à la mise en ligne.

---
## Démarrer

| Vous êtes | Vous faites |
|---|---|
| **Dev, sur Claude Code** | ouvrir Claude Code à la racine du dépôt Foyer et taper **`/foyer`**, avec une phrase qui décrit l'application |
| **PO, sur ChatGPT ou Qwen** | coller le prompt PO de l'adaptateur générique, joindre le dispatcher et le registre |
| **Autre outil** (OpenCode, Codex, Aider) | donner `pilote/BOOTSTRAP.md` à l'agent |

Le pilote pose **une** question (nouveau, rétrofit, release, exploitation, export, décommissionnement) et crée le **registre**. Le projet vit **à côté** du dépôt Foyer, jamais dedans.

---
## Les quatre commandes

| Commande | Ce qu'elle fait |
|---|---|
| `/foyer` | amorce ou reprend un projet |
| `/foyer-status` | dit où on en est : étape, gates, arbitrages. Ne change rien |
| `/foyer-next` | exécute la prochaine étape, jusqu'au prochain arrêt |
| `/foyer-bascule` | prépare un point irréversible et pose la question |

Sans Claude Code : « statut », « prochaine étape », en clair.

---
## Le registre : ce que vous lisez, ce que vous décidez

Une source de vérité **commitée**, partagée entre le dev et le PO.

Le pilote ne vous pose que deux sortes de questions :

- des **questions métier**, en langage clair ;
- des **arbitrages 🔴**, aux points irréversibles : il a réuni la preuve, il vous demande **comment** y aller, jamais s'il faut y aller.

Un **gate rouge** arrête le pilote : il corrige la cause, il ne force pas.

---
## Mettre en ligne : trois choses, posées une fois

1. **La cible, au registre** : l'hébergeur, l'alias SSH, l'instance, l'adresse publique. Demandée une seule fois ; « aucune » est une réponse.
2. **Ce qui identifie le compte, hors de git** : dans un fichier local du projet, après vérification que git l'ignore.
3. **Le jeton d'API de l'hébergeur**, dans le `.env` du projet, **posé par vous à la main, jamais dans la conversation**.

> Le registre ne porte **ni jeton, ni mot de passe, ni nom de compte**.

La livraison autonome et le retour arrière automatique **supposent le jeton**.

---
## À chaque livraison

1. Tous les gates verts sur le dernier commit, arbre propre ; la **répétition locale** du déploiement en fait partie.
2. Recherche d'une **migration de schéma**.
3. Le script de déploiement du projet.
4. **Un seul passage** du smoke, au profil public.
5. Vert : version en service, commit et version précédente au registre.

---
## Quand le pilote s'arrête, et ce qu'il fait seul

| Situation | Le pilote | Vous |
|---|---|---|
| Gate rouge | n'envoie rien, corrige | rien |
| **Migration de schéma** | arrêt avant tout envoi | sauvegarde vérifiée ? quand ? et si le smoke échoue ? |
| Smoke rouge après livraison | **remet la version précédente** seul | rien |
| Encore rouge après le retour | arrêt « instance dégradée » | décider |
| **Bascule de domaine** | prépare et s'arrête | **vous** basculez le DNS |
| **Données réelles** | arrêt | décider |
| Pas de jeton | s'arrête et dit quoi faire | poser le jeton, ou agir à la main |

---
## Trois règles chez l'hébergeur

- **Un seul passage du smoke, au profil public** : le parcours complet en rafale a fait bloquer l'adresse du poste pour tous les sites du compte.
- **Jamais de test de charge chez l'hébergeur**, ni de processus long dans une session SSH.
- **Une adresse neuve attend son certificat** quelques minutes : on ne relance pas.

---
## Ce qui est prouvé, et ce qui ne l'est pas

- **Prouvé chez l'hébergeur** : le déploiement des trois kits par leur script dans sa version d'alors, joué deux fois, et leur smoke public.
- **Prouvé par la répétition locale seulement** : le script qui crée base et site par l'API, et le script de retour arrière.
- **Non prouvé** : la phase L menée de bout en bout par le pilote sur un projet réel, et le chargement des sous-agents.

On le dit, plutôt que de le laisser croire.
