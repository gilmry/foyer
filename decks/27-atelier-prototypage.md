---
titre: L'atelier de prototypage, la vitesse sans la fragilité
resume: Découvrir par l'UX devant un utilisateur réel, avec l'hexagonale imposée dès le premier fichier et un journal d'intentions qui rend le prototype rétrofitable.
sources: skills/prototypage-atelier.md, skills/migration-projet-existant.md, KITS.md
---
# L'atelier de prototypage

L'outil qui objective : **l'utilisateur réel devant un prototype**. On découvre par l'UX, on consolide ensuite par le domaine.

---
## Le problème

- Les outils de génération d'interface produisent **vite** quelque chose de séduisant, mais les règles métier y finissent **éparpillées** entre composants, routes et politiques de base.
- L'approche Foyer, domaine d'abord, est **solide mais lente** à montrer quelque chose.

L'atelier garde la vitesse du premier, et pose **dès le premier fichier** la forme qui rend le prototype rétrofitable.

---
## L'atelier : un conteneur par session

| Pièce | Rôle |
|---|---|
| **Agent** (dans un terminal web) | lit et écrit le workspace, lance des commandes |
| **Front** (Vite) | rechargement à chaud |
| **Back** (FastAPI, `--reload`) | redémarre en moins d'une seconde |
| **Interface** | le terminal de l'agent et l'aperçu, côte à côte |

Le workspace est **partagé** ; le front relaie `/api` vers le back : même origine, pas de CORS.

---
## La forme imposée dès le départ

Un fichier de règles permanentes (`CLAUDE.md` ou `AGENTS.md`) impose l'**hexagonale** :

- `domain/` : les règles métier, en code pur. **Le métier ne se perd pas dans l'interface.**
- `application/` : les ports, un cas d'usage par fichier.
- `adapters/` : HTTP en entrée, persistance en sortie.
- Chaque cas d'usage a un test avec un adaptateur en mémoire.

Les dépendances entre couches se vérifient **par un outil** (`import-linter`), pas par la bonne volonté de l'agent.

---
## Le journal d'intentions

L'agent consigne chaque règle métier demandée dans **`docs/intentions.md`**, avec la phrase de l'utilisateur.

Au rétrofit, c'est lui qui sépare :

- une **règle voulue** (gardée, avec son test) ;
- d'un **comportement accidentel** (corrigé, consciemment, en le nommant).

Le golden master copie tout, bugs compris ; le journal dit ce qui était voulu.

---
## Les garde-fous

- **Altérité** : **données fictives uniquement** ; les prompts partent chez le fournisseur du modèle.
- **Réversibilité** : marqué « prototype, pas un produit » ; jamais mis en production tel quel.
- **Le jeton de l'agent est le point faible** :
  - ports liés à `127.0.0.1`, et un proxy HTTPS avec authentification devant tout accès distant ;
  - ne monter que le workspace : ni socket Docker, ni clés SSH, ni dossier personnel ;
  - utilisateur non root, `cap_drop: ALL`, `no-new-privileges` ;
  - secret **chiffré par SOPS et age**, en clair **seulement en mémoire** ;
  - à défaut d'un compte personnel, une clé d'API dédiée, plafonnée et révocable.

---
## Portabilité

- La configuration (Compose, Dockerfiles, secrets chiffrés) vit **dans Git** : `git pull` puis le lancement suffisent ailleurs.
- Une archive complète du poste est possible, mais **chiffrée**, sans jeton ni clé age.

---
## La sortie : un rétrofit

1. Le prototype est **validé avec de vrais utilisateurs**.
2. On pousse : code, `domain/`, `docs/intentions.md`, parcours validés ; **ni secret ni donnée réelle**.
3. Le **rétrofit** le fait entrer dans le **kit de sa stack**.

Si l'hexagonale a été respectée, la phase d'extraction se réduit : il reste le harnais, le contrat et les gates.

> Le coût est **reporté** sur le rétrofit : plus la forme a été respectée, moins il coûte.
