# Skill — Générer un dépôt cible pour Sluis

*Skill enfant de la primitive `../Boucle-de-retroaction.md`. L'outil qui **objective** n'est ni un test ni un analyseur de ce dépôt : c'est **le verdict de Sluis lui-même**, l'outil MCP `sluis_verifier_depot`, qui applique les règles que Sluis appliquera à l'exécution. Invoque `gates.md` et `convergence-iac.md`. Lit l'archétype (`../bmad/archetypes.md`). Côté Sluis : ADR-034, « le contrat du dépôt cible ».*

> **Règle cardinale.** Ce skill **ne recopie pas le contrat**. Il ne nomme aucun chemin, aucune clé, aucun nom de check-run. Il dit où lire le contrat et comment se faire juger. Une règle recopiée ici dériverait de Sluis au premier changement ; c'est exactement ce qu'ADR-034 interdit.

---

## Qui fait quoi

- **Toi (la skill)** : tu **écris** les fichiers du projet. Tu ne les exécutes jamais.
- **Sluis** : il **lit, juge, puis exécute**. Il détient le contrat et le publie.
- **L'humain** : il valide chaque point irréversible et la proposition finale.

Aucune brique ne détient tout : celui qui écrit ne juge pas son propre travail, celui qui exécute n'écrit pas ce qu'il exécute.

## Le cercle

- **Conception** — tu **lis le contrat** à une **version étiquetée** de Sluis : le fichier `contrat/depot-cible.v1.json` de ce tag, ou la sortie de `sluis contract` du binaire de ce tag. Jamais `main`, jamais ta mémoire d'une session précédente. Tu notes le tag et le champ `version` dans le registre d'état du pilote.
- **Construction** — tu génères ce que le contrat demande, rien de plus : l'arborescence d'infrastructure, la déclaration de charge, les profils de cluster, les cellules, les modules OpenTofu avec leur fichier de verrouillage, le workflow de Tier 1 **copié du gabarit de Sluis** (jamais réécrit), et une CI dont les jobs de gate portent les noms du contrat. Pour la CI, pars des gabarits de `../tools/gates/github/workflows/` : ils sont déjà nommés selon le contrat.
- **Résultat** — un dépôt candidat, non proposé.
- **Évaluation** — tu appelles **`sluis_verifier_depot`** avec la racine du dépôt. Le verdict dit `conforme`, liste les `ecarts` (bloquants, avec règle, chemin et détail) et les `remarques` (non bloquantes).
- **Amélioration** — chaque écart se corrige à la source, puis tu rappelles l'outil. Tu ne contournes jamais un écart en modifiant ce que Sluis lit pour le tromper (renommer un job trivial, vider une section).

## Condition de sortie

Tu proposes le dépôt **seulement** quand :

1. le verdict est `conforme` ;
2. les remarques sont **présentées à l'humain**, pas tues : un dossier non reconnu ou des fournisseurs non jugés (liste blanche vide sur le Sluis interrogé) sont des faits qu'il doit voir ;
3. les gates de `gates.md` sont vertes sur le dépôt lui-même.

Un dépôt non conforme est refusé à l'admission par Sluis. Le proposer quand même, c'est déplacer l'échec vers le déploiement, au pire moment.

## Conditionnement par archétype

- **stateless** — la gate de retour de migration n'est pas exigée.
- **stateful** — elle l'est : le gabarit `postgresql-migrations` la nomme selon le contrat, et Sluis la lit si son déploiement déclare l'archétype `stateful`.
- **API-first**, **full-stack** — aucune règle de plus côté contrat à ce jour ; le contrat fait foi si cela change.

## Points irréversibles

- **La forme du contrat** est irréversible côté Sluis (ADR-034) : un dépôt généré selon une version se reprend à la main si la version change. Une **nouvelle version** du contrat se signale à l'humain, elle ne se suit pas en silence.
- **La liste blanche des fournisseurs** OpenTofu appartient au déploiement de Sluis, pas au dépôt : tu ne la choisis pas, tu la demandes.
- **Le mapping branche → environnement** et le **workflow de Tier 1** portent l'approbation humaine ; y toucher se présente avec le motif et l'état, **l'humain valide**.

## Ce que le projet hérite de la plateforme Sluis

*Résumé pour comprendre, pas un contrat : les ADR de Sluis (dépôt public de Sluis, `docs/adr/`) font foi, et ce résumé se corrige sur eux. On n'y lit aucun chemin ni aucune clé à générer.*

Sluis a deux parties distinctes (ADR-044). Le **noyau** est le serveur MCP : test de charge, verdict, demande de mise en production. Il ne dépend de rien d'autre. La **plateforme commune** est le socle dont les SaaS héritent la sécurité. Elle s'atteint **par paliers**.

**Une seule pile, d'un nœud à trois (ADR-029).** **K3s**, posé et durci par **Ansible**, et **Flux**, seul réconciliateur GitOps, qui déchiffre les secrets par SOPS et age. L'agent n'a **jamais** accès au cluster : il écrit le dépôt, Sluis juge, Flux applique ce que l'approbation a laissé passer. Passer d'un à trois nœuds ne change ni Flux ni les manifestes, seulement les réplicas. Jamais deux nœuds.

**Les briques communes :**

| Brique | Rôle | Règle qui compte pour le projet |
|---|---|---|
| **OpenBao** (ADR-017, ADR-018) | Gardien de la seule **clé maîtresse**, par son moteur *transit* | Il ne stocke aucune donnée applicative. Le backend lui demande d'envelopper ou de désenvelopper une clé de données : **une clé par personne**, et la détruire efface la personne partout, sauvegardes comprises. Côté kit : le port `Chiffreur`, avec un adaptateur OpenBao en production et un adaptateur local pour les gates |
| **CloudNativePG** (ADR-026) | Les bases PostgreSQL, chacune dans son espace de noms | Un principal et des répliques sur des nœuds distincts, pas de multi-maître. Archivage continu des WAL dans **une autre région**. Une sauvegarde trop vieille bloque la barrière de déploiement |
| **Keycloak** (ADR-041, ADR-042) | Le fournisseur d'identité des utilisateurs des SaaS | **Un realm par SaaS**. Le SaaS parle **OIDC** (code d'autorisation et PKCE), ne voit jamais de mot de passe, et rattache ses données à **son propre identifiant**, associé au `sub`, jamais au courriel. Configuration déclarée dans Git par OpenTofu. Sa base est une base CloudNativePG à part. Un second Keycloak, **de plateforme**, sert les humains et les machines qui administrent (FIDO2, jetons courts) |
| **Les applicatifs** | Les SaaS, déployés par Flux | Un espace de noms par SaaS, sa base CloudNativePG, son realm Keycloak, ses enveloppes OpenBao. Seule l'entrée HTTP des applications est exposée |

**Trois zones, puis un seul cluster au démarrage.** La cible sépare trois zones (ADR-014) : **1 la production** (SaaS, bases, Keycloak des SaaS), **2 la confiance** (OpenBao, Keycloak de plateforme, supervision), non exposée, et **3 le hors-ligne** (sauvegardes hors site, témoin externe, archive des preuves, en ajout seul). Par économie, une **dérogation bornée** (ADR-043) fait cohabiter les zones 1 et 2 sur **un seul cluster K3s à un nœud**, chacune dans son espace de noms. La dérogation prend fin au **premier revenu** : les zones et les serveurs s'éclatent alors en **plusieurs clusters ou machines**.

Ce qui ne cohabite **jamais**, même pour économiser : la supervision et le cluster qu'elle surveille ; le Sluis exécutant et le cluster où vit OpenBao ; la zone 3 et le reste.

**Les mesures conservatoires** rendent l'éclatement peu coûteux, et elles sont à tenir dès le premier jour (ADR-043, ADR-044) : des noms DNS stables pour les émetteurs de jetons (le `iss` ne change jamais) ; un espace de noms, un répertoire Git et une Kustomization Flux par future zone ; des NetworkPolicy fermées par défaut ; des bases séparées par zone ; des destinataires SOPS distincts par zone ; des étiquettes de nœud. Éclater, c'est **pointer un autre cluster** sur le répertoire de la zone. Avant chaque migration, une **restauration déchiffrée** est jouée sur un environnement jetable : on désenveloppe une donnée témoin et une donnée réelle, et sans restauration verte de moins de 24 heures, la barrière refuse.

**Les paliers (ADR-044).** Un palier s'ouvre sur un **événement réel**, jamais sur une date :

| Palier | Déclencheur | Ce qu'il apporte |
|---|---|---|
| 0 | maintenant | images par empreinte, SOPS et age, sauvegardes chiffrées hors hôte avec restauration testée chaque semaine, noyau Sluis |
| 1 | un premier SaaS ouvre des comptes | un Keycloak, un realm par SaaS, passkeys |
| 2 | un premier revenu | K3s à un nœud, Flux, CloudNativePG, Keycloak de plateforme et OpenBao dans le même cluster |
| 3 | un revenu qui paie les machines | éclatement des zones en plusieurs machines, seconde production éphémère, exercices de reprise |
| 4 | une charge ou un contrat qui l'exige | trois nœuds, Keycloak en haute disponibilité, CyFun Essential complet |

**Ce que le projet doit donc faire dès le départ, quel que soit le palier** : parler OIDC dès qu'il a des comptes, derrière un port du kit ; un identifiant interne par personne ; le port `Chiffreur` avant le chiffrement (un adaptateur sans effet au palier 0) ; aucun secret dans le code. Ainsi l'arrivée de Keycloak, d'OpenBao ou d'un second cluster est une affaire de **configuration**, pas de réécriture.

## Alignement du poste et de la production : k3d sur WSL, K3s chez OVHcloud

> **Décidé** : [ADR-alignement-k3d-k3s](ADR-alignement-k3d-k3s.md), accepté par le PO le 2026-11-29 ; la même décision est proposée côté Sluis.

**L'idée : une seule pile, deux substrats.** k3d fait tourner **K3s lui-même** dans des conteneurs Docker. Sur le poste (WSL), il donne donc la **même distribution** que la production K3s chez OVHcloud, et non une imitation. C'est la règle des gates (`gates.md` : mêmes commandes en local et en CI), étendue à la plateforme : ce qui passe sur le poste passe en production pour les mêmes raisons.

| | Poste : **k3d sur WSL** | Production : **K3s chez OVHcloud** |
|---|---|---|
| Distribution | K3s, même version que la production (épinglée) | K3s |
| Pose de la machine | Docker et k3d ; pas de durcissement d'hôte | Ansible : durcissement, chiffrement du disque, pare-feu, supervision |
| Réconciliation | Flux, sur le même dépôt et les mêmes Kustomizations par zone | Flux |
| Bases | CloudNativePG, mêmes manifestes | CloudNativePG, WAL archivés dans une autre région |
| Clé maîtresse | OpenBao, déverrouillage de développement, **clé jetable** | OpenBao, déverrouillage par le KMS de l'hébergeur |
| Identités | Keycloak, mêmes realms déclarés par OpenTofu, comptes de test | Keycloak, comptes réels |
| Secrets | SOPS et age, **clés temporaires** de test | SOPS et age, clés de production |
| Exposition | aucune : le poste relève, il n'écoute pas | l'entrée HTTP des applications seulement |
| Données | jamais de donnée réelle | données réelles |

**Ce que l'alignement apporte.**

1. **Le déploiement se répète avant d'être fait** : le dépôt jugé conforme par Sluis est d'abord réconcilié par Flux sur k3d. Un manifeste qui ne converge pas sur le poste ne part pas.
2. **L'éclatement se répète aussi** : k3d crée **plusieurs nœuds** et **plusieurs clusters** sur un même poste. On y joue le passage à trois nœuds, et la sortie de la zone 2 vers un second cluster, en pointant ce cluster sur le répertoire de la zone. La restauration déchiffrée d'ADR-043 peut s'y exercer sur des clés jetables.
3. **Les adaptateurs restent les mêmes** : le port `Chiffreur` parle à un vrai OpenBao, l'application à un vrai Keycloak. L'adaptateur local ne sert plus qu'aux gates unitaires.

**Ce qu'il ne prouve pas, et qu'on nomme.** Le durcissement de l'hôte, le chiffrement du disque, le déverrouillage par le KMS, l'archivage dans une autre région, la latence réseau et la **capacité** de la machine de production : rien de cela ne se vérifie sur le poste. La capacité se mesure avec le noyau de Sluis (test de charge), jamais en extrapolant depuis WSL. Les écarts de version (K3s, opérateurs) se lisent au registre : une version épinglée différente entre les deux substrats est un écart, pas un détail.

**Sobriété du poste.** Un cluster k3d complet (OpenBao, CloudNativePG, Keycloak, les SaaS) pèse sur un poste WSL : on le lance pour répéter, on l'arrête et on le supprime après, comme les autres conteneurs. Les opérations lourdes passent sous le même verrou que les gates lourds.

## Coût

**Peu de tokens, cycles courts** : un appel d'outil en lecture par tour, sans infrastructure louée. C'est le moins cher des cercles de production, et celui qui en évite le plus d'échecs tardifs.

---

*Registre guidance ; le blocage (refus à l'admission, refus avant `tofu init`, refus de dispatch) est l'enforcement, et il vit dans Sluis. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
