# ADR-005 — L'UI Foyer : un poste de pilotage web, derrière Traefik, qui sait qui pilote et avec quoi

- **Statut** : **accepté par le superviseur le 2026-11-29**
- **Date** : 2026-11-28
- **Périmètre** : `kit-actix/atelier/` (premier projet cible), puis `pilote/` du dépôt Foyer
- **S'articule avec** : ADR-002 (protection par personne), ADR-004 (Kubernetes par zone), mémoire
  « UI agnostique du harnais » ; `pilote/adapters/{claude,generic,opencode}/` ; ADR-006 (le cycle
  de vie complet piloté depuis cette UI) ; ADR-007 (le cockpit : tous les produits et la coopérative).

## Contexte

Le PO veut une **UI web qui fait tourner Foyer**, joignable **depuis internet** derrière **Traefik
avec authentification**. Elle donne un terminal (ttyd) où tourne un harnais de code (Claude Code
par défaut, OpenCode au choix). Elle **s'hydrate de composants selon la commande Foyer lancée ou
le bouton pressé**. Elle **identifie qui est le pilote et quel skill il utilise**.

Le ttyd est un **shell distant** sur un conteneur qui détient un jeton de modèle et peut écrire
dans le dépôt : l'exposer, c'est exposer ce shell.

## Décision

### 1. Une seule entrée : Traefik, et rien derrière sans authentification

```
internet ─HTTPS─▶ Traefik ─forwardAuth─▶ UI Foyer (/api/auth/verifier)
                     ├─ /            UI Foyer (Astro + Svelte, îlots)
                     ├─ /terminal/   ttyd ─▶ harnais (claude | opencode)
                     ├─ /journaux/   Dozzle ─▶ proxy de socket en lecture seule
                     └─ app.<hôte>   l'application développée (HMR)
```

- Traefik termine le TLS (CA de test en local, ACME en ligne) et **chaque route** passe par le
  middleware `forwardAuth`, y compris le terminal et les journaux. Aucun service n'a de port
  publié à part Traefik.
- **L'UI Foyer est une application à part entière, construite avec les kits Foyer** : front
  **Astro + Svelte** (page statique, un îlot par panneau), back **FastAPI** repris du
  **kit-fastapi** (hexagonal, identité interne, sessions `__Host-`, même contrat d'API que le
  kit-actix). Elle ne partage rien avec l'application développée : si l'agent casse
  l'application, le poste de pilotage reste debout.
- Le back gagne trois routes : `GET /api/auth/verifier` (pour le `forwardAuth` de Traefik : 200 et
  l'en-tête `X-Foyer-Pilote`, sinon 401), `GET /api/evenements` (SSE, point 3) et
  `GET /api/registre` (lecture du registre d'état du projet cible).
- **Pas d'exposition sur internet avant la double authentification (#46)** et un passage du
  pentester : un mot de passe seul ne protège pas un shell. D'ici là, Traefik écoute sur
  `127.0.0.1`.

### 2. Qui pilote, avec quel rôle, quel skill : un journal d'événements neutre

L'UI ne parle à **aucune API propre à un harnais**. Chaque adaptateur écrit le même journal,
`.foyer/evenements.jsonl` dans le projet cible (ignoré par git), une ligne par événement :

```json
{"quand":"2026-11-28T21:04:05Z","harnais":"claude","pilote":"<identifiant>","type":"skill","nom":"cycle-dev"}
```

| `type` | Quand | Écrit par (Claude Code) | Écrit par (OpenCode) | Générique |
|---|---|---|---|---|
| `commande` | `/foyer-next`, `/foyer-status`… | hook `UserPromptSubmit` | plugin | l'agent, sur consigne du cœur |
| `role` | un rôle `pilote/roles/` prend la main | hook `PreToolUse` sur les sous-agents `foyer-*` | plugin | l'agent |
| `skill` | un skill de `skills/` est chargé | hook `PreToolUse` sur `Skill` et sur la lecture de `skills/*.md` | plugin | l'agent |
| `gate` | un gate rend son statut | le gate-runner (commande, code de sortie) | idem | idem |
| `arbitrage` | un point irréversible attend le PO | `/foyer-bascule` | idem | idem |

- **Le pilote** est la personne authentifiée par Traefik ; l'UI le transmet au conteneur de
  l'agent (`FOYER_PILOTE`) à l'ouverture de la session, et chaque événement le porte.
- Le **registre d'état** reste la source de vérité ; le journal ne fait que dire ce qui se passe
  maintenant. L'UI lit les deux.
- Ni jeton, ni mot de passe, ni contenu de prompt dans le journal : un nom de commande, de rôle,
  de skill ou de gate, et un statut.

### 3. L'UI s'hydrate : un événement, un composant

L'UI est une page Astro statique ; chaque panneau est un îlot Svelte. Le serveur de l'UI suit le
journal et le pousse par SSE (`/api/evenements`). Correspondance :

| Événement ou bouton | Composant hydraté |
|---|---|
| `commande foyer-status` | registre : porte, phase, rôle à jouer, gates |
| `commande foyer-next`, `role *` | carte du rôle (persona, ce qu'il fait, ce qu'il rend) |
| `skill *` | infobulle et carte du skill (le pourquoi, l'outil d'objectivation) |
| `gate *` | tableau des gates, le rouge en tête avec sa commande |
| `arbitrage *` | formulaire d'arbitrage de modalité (PO seulement) |
| bouton « Application » | iframe de l'application, cadre mobile |
| bouton « Journaux » | iframe Dozzle |

Un bouton de l'UI **envoie la commande dans le terminal** (même origine que ttyd, par Traefik) :
l'UI ne fait jamais elle-même ce que fait une commande, elle la lance et l'observe.

### 4. Un agent par pilote

Un conteneur d'agent par pilote authentifié (le jeton du modèle est celui de cette personne,
injecté par SOPS en mémoire) ; workspace limité au projet cible ; ni socket Docker, ni `$HOME` de
l'hôte. En local, un seul pilote : un seul agent.

## Alternatives écartées

- **Authentification propre à chaque service** (identifiants ttyd, Dozzle sans rien) : autant de
  portes que de services, et aucune identité commune pour savoir qui pilote.
- **Lire l'état dans l'API du harnais** (transcriptions de Claude Code, serveur d'OpenCode) : lie
  l'UI à un outil, contraire au principe du cœur ouvert et des fins adaptateurs.
- **Le back du kit-actix pour l'UI** : l'UI et l'application développée tomberaient ensemble,
  et le PO a choisi FastAPI pour l'UI.
- **nginx comme entrée** : pas de `forwardAuth` natif ni d'ACME ; Traefik est déjà la porte de
  Sluis (k3s) et du gate `k8s`.

## Conséquences

- L'atelier du kit-actix passe de nginx à Traefik ; l'UI Foyer s'y ajoute comme service
  (`foyer-ui`, back FastAPI et front Astro statique).
- Le kit-fastapi ne protège pas encore les données par personne (ADR-002 du kit-actix) : l'UI ne
  stocke que l'identifiant des pilotes et leur mot de passe haché, jusqu'au portage de cette
  protection.
- Les adaptateurs `pilote/adapters/*` gagnent l'écriture du journal d'événements (hooks pour
  Claude Code, plugin pour OpenCode, consigne pour le générique).
- Un gate `atelier` prouve : sans session, terminal, journaux et application répondent 401 ; avec
  session, 200 et `X-Foyer-Pilote` ; le proxy de socket refuse toute écriture ; un événement écrit
  dans le journal arrive par SSE et hydrate le bon composant ; hot reload du back et du front.

## Points ouverts

- Double authentification (#46) et passwordless avant toute exposition sur internet.
- Filtrage du réseau sortant de l'agent (fournisseur du modèle, registres).
- Emplacement final : l'UI vit d'abord dans le kit-actix (premier projet cible) ; elle rejoindra
  `pilote/ui/` du dépôt Foyer quand son contrat sera stable.
- Plusieurs pilotes simultanés sur un même projet (verrou du registre).
