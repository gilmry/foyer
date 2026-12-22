---
titre: Les kits Foyer, cloner et ça marche
resume: Des squelettes hexagonaux prêts à piloter, une même loi pour tous, des adaptateurs enfichables prouvés par la même suite de gates, et deux niveaux de preuve de déploiement.
sources: KITS.md, skills/contrat-api.md, skills/deploiement-heberge-infogere.md, pilote/defaults.md
---
# Les kits Foyer

Un **kit** = un squelette exécutable, avec son harnais de gates et sa preuve de valeur.

**Cloner, et ça marche** ; puis remplacer le domaine d'exemple par le métier voulu.

---
## Tout adaptateur est un choix enfichable

Le cœur (domaine et application) est **pur et stable** : il ne connaît ni le framework HTTP ni le stockage.

- **Adaptateur HTTP** : FastAPI, Starlette, API Platform, vanilla, Actix… Le port, ce sont les cas d'usage ; le framework n'est qu'un traducteur.
- **Adaptateur de persistance** : **CQRS SQL pur** ou **ORM**, derrière le même port de repository.

Chaque kit livre **au moins deux choix par adaptateur**, et la **même suite de gates** passe quel que soit le choix.

---
## La loi commune

- **Hexagonal** : domaine pur → application (cas d'usage, ports) → adaptateurs → HTTP → frontend.
- **HTTP soigné** : désérialisation stricte, exceptions du domaine traduites en 400, 404, 409.
- **Migrations réversibles** (`up`/`down`), tracées par l'outil du kit ; aucune n'est rejouée.
- **Contrat matérialisé** : OpenAPI → **client généré** → gate `contrat`.
- **Îlots d'abord** : Astro et îlots Svelte, découplés par le client généré.
- **Triple harnais** sur un seul parcours : E2E, visuel, documentation vivante.

---
## Deux invariants appris en production

- **Login sans privilège** : tous les gates se connectent avec un login qui n'est ni administrateur ni propriétaire, comme chez un hébergeur. Le gate `integration` échoue sinon.
- **Déployable hors conteneur** : Docker sert aux gates, pas à la production. Chaque kit porte un script de déploiement rejouable et un gate **`deploiement`** qui répète le déploiement en local avant d'aller chez l'hébergeur.

Les gates tournent sur des **images Docker publiques** uniquement.

---
## La famille

| Kit | Adaptateur HTTP | Persistance | Base | Authentification |
|---|---|---|---|---|
| **kit-fastapi** | FastAPI ↔ Starlette | CQRS SQL ↔ SQLAlchemy | PostgreSQL | cookie et jeton porteur, cloisonnement par propriétaire |
| **kit-php** | API Platform ↔ vanilla PHP | CQRS SQL ↔ Doctrine | MySQL / MariaDB | Symfony Security, cloisonnement par propriétaire |
| **kit-actix** | Actix ↔ Axum (Rust) | CQRS (`sqlx`) ↔ ORM (`sea-orm`) | PostgreSQL | cookie et jeton porteur, cloisonnement par propriétaire |

Tous : Astro et Svelte en front. Un même parcours de référence (créer, lister, basculer, supprimer), rejoué **pour chaque combinaison**.

---
## Deux niveaux de preuve, à ne pas confondre

| Niveau | Ce que c'est |
|---|---|
| **Répétition locale** (gate `deploiement`) | le vrai script, joué deux fois sur une cible jetable qui ressemble à l'hébergeur, puis le smoke contre son adresse |
| **Déploiement réel** | le même smoke contre l'adresse publique |

Les trois kits sont prouvés contre une adresse publique, **avec le script d'alors**. La création par l'API et le retour arrière ne sont prouvés qu'en répétition locale, contre un faux serveur d'API.

---
## Ce que le déploiement réel a appris

- kit-actix : un **binaire construit sur le poste**, même distribution que le serveur.
- kit-fastapi : **huit combinaisons** (deux montages, deux adaptateurs HTTP, deux persistances).
- kit-php : **quatre combinaisons**, `vendor/` construit sur le poste.
- Un défaut que la répétition ne montrait pas (un refus 413 perdu derrière le frontal) a été **trouvé, puis corrigé**.

---
## Le choix du kit, sans friction pour le PO

- L'archétype et la pile sont des **défauts annoncés**, pas des questions.
- L'agent choisit le kit selon l'archétype et le contexte (langage déjà présent, préférence exprimée en clair), **l'annonce en une phrase**, et continue.
- Le PO ne tranche que le **métier**.

---
## Ajouter un kit : le contrat minimal

Sur un clone frais :

```bash
bash docker/build.sh
bash harness/ci.sh
```

Tous les gates au vert **jusqu'à la preuve de valeur**, gate `deploiement` compris, avec un domaine trivial (une entité, quatre opérations) et les **mêmes noms de gates** que le contrat du pilote.
