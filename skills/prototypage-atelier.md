# Skill — Atelier de prototypage (la vitesse du vibe coding, sans sa fragilité)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, placé **avant** le cycle de fabrication. L'outil qui objective est l'**utilisateur réel devant un prototype** : on découvre par l'UX, on consolide ensuite par le domaine. Le comment exécutable est dans `../tools/atelier/` (exemples suffixés `.example`). La sortie de l'atelier est l'entrée d'un rétrofit (`migration-projet-existant.md`, § Point d'entrée : un prototype).*

---

## Le problème

Les outils « à la Bolt » produisent vite une interface séduisante, mais les règles métier y finissent éparpillées entre composants, routes et politiques de base de données. À l'inverse, l'approche Foyer, domaine d'abord, est solide mais lente à montrer quelque chose. L'atelier garde la vitesse du premier et pose, **dès le premier fichier**, la forme qui rend le prototype rétrofitable.

## L'atelier

Un conteneur par session, sur le poste du porteur ou un serveur qu'il gère lui-même :

| Pièce | Rôle |
|---|---|
| **Agent** (Claude Code dans un terminal web, ou un autre agent) | lit et écrit le workspace, lance des commandes |
| **Front** (Vite) | hot reload : chaque modification arrive au navigateur sans recharger la page |
| **Back** (FastAPI sous `uvicorn --reload`, ou équivalent) | redémarre en moins d'une seconde à chaque modification |
| **Interface** | le terminal de l'agent et l'aperçu, côte à côte |

Le workspace est **partagé** : quand l'agent écrit un fichier, le front et le back le voient aussitôt. Le front relaie `/api` vers le back : même origine, pas de CORS.

## La forme imposée dès le départ

Un fichier de règles permanentes à la racine du workspace (`CLAUDE.md` pour Claude Code, `AGENTS.md` pour les autres agents) impose l'**architecture hexagonale** au back-end :

- `domain/` : les règles métier, en code pur, sans aucun framework. **C'est le fichier de domaine** : le métier ne se perd pas dans l'interface.
- `application/` : les ports et un cas d'usage par fichier.
- `adapters/` : HTTP en entrée, persistance en sortie ; ils dépendent de l'application, jamais l'inverse.
- Chaque cas d'usage a un test avec un adaptateur en mémoire.
- L'agent consigne chaque règle métier demandée dans `docs/intentions.md`, avec la phrase de l'utilisateur. C'est ce journal qui, au rétrofit, sépare une **règle voulue** d'un **comportement accidentel**.

Le respect des dépendances entre couches se vérifie par un outil (`import-linter` en Python), pas par la bonne volonté de l'agent.

## Garde-fous — la grille de veto

- **Altérité** — **données fictives uniquement** : les prompts partent chez le fournisseur du modèle. Aucune donnée réelle d'utilisateur ne touche l'atelier.
- **Réversibilité** — le prototype est marqué « prototype, pas un produit ». Il n'est jamais mis en production tel quel : il en sort par un rétrofit, avec la pipeline Foyer complète.
- **Le jeton de l'agent est le point faible.** Qui prend la main sur le conteneur peut utiliser le compte du modèle. D'où :
  - les ports liés à `127.0.0.1`, et devant tout accès distant un reverse proxy HTTPS avec une vraie authentification ;
  - ne monter que le workspace : ni socket Docker, ni clés SSH, ni dossier personnel ;
  - un utilisateur non root, `cap_drop: ALL`, `no-new-privileges` ;
  - le **secret chiffré dans le dépôt** (SOPS et age), déchiffré au lancement et présent en clair **seulement en mémoire** ; la clé age gardée à part, hors de tout export ;
  - à terme, le réseau sortant de l'agent limité aux domaines nécessaires (fournisseur du modèle, registres de paquets), pour borner une exfiltration ;
  - à défaut d'un compte personnel, une clé d'API dédiée, plafonnée et révocable, aux dégâts bornés.
- **Partager l'atelier** avec d'autres personnes sur son propre abonnement : vérifier d'abord les conditions du fournisseur du modèle.

## Portabilité

La configuration (Compose, Dockerfiles, secrets chiffrés) vit dans Git : `git pull` puis le lancement suffisent sur une autre machine. Une archive de poste complète (export WSL, par exemple) est possible, mais elle se chiffre, et elle ne doit contenir ni jeton ni clé age.

## Sortie de l'atelier

Le prototype est validé avec de vrais utilisateurs. On pousse alors sur le dépôt : code, `domain/`, `docs/intentions.md`, parcours validés, sans secret ni donnée réelle. Puis le rétrofit le fait entrer dans le kit de la stack (`../KITS.md`).

## Coût

Peu de wall-clock pour l'idée, c'est le but. Le coût est **reporté** sur le rétrofit : plus la forme imposée a été respectée, moins il coûte.

---

*Registre guidance ; l'atelier n'est jamais un environnement de production. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
