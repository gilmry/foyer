---
titre: Sluis, la plateforme K3s, OpenBao, CloudNativePG et Keycloak
resume: Un noyau MCP qui juge et demande, une plateforme commune atteinte par paliers, un seul cluster au démarrage et plusieurs à l'éclatement.
sources: skills/depot-cible-sluis.md, skills/ADR-alignement-k3d-k3s.md, skills/convergence-iac.md, skills/conformite.md
---
# Sluis

La plateforme qui juge, exécute et héberge les SaaS : K3s, OpenBao, CloudNativePG, Keycloak.

---
## Qui fait quoi

- **Foyer (le pilote, ses skills)** : il **écrit** le dépôt du projet ; il ne l'exécute jamais.
- **Sluis** : il **lit, juge, puis exécute**. Il détient le contrat du dépôt cible et le publie.
- **L'humain** : il valide chaque point irréversible.

> Celui qui écrit ne juge pas son propre travail ; celui qui exécute n'écrit pas ce qu'il exécute.

Le verdict de Sluis (`sluis_verifier_depot`) est l'**outil qui objective** : `conforme`, ou une liste d'écarts bloquants.

---
## Deux choses distinctes

| | **Noyau** | **Plateforme commune** |
|---|---|---|
| Ce que c'est | le serveur MCP : test de charge, verdict, demande de mise en production | le socle dont les SaaS héritent la sécurité |
| Dépend de | rien | des paliers |

Une campagne de charge et une demande de mise en production marchent **dès le palier 0**. La plateforme, elle, s'atteint palier par palier.

---
## Une seule pile, d'un nœud à trois

- **Ansible** pose et durcit la machine (système, chiffrement du disque, pare-feu, supervision) **et installe K3s**.
- **Flux**, seul réconciliateur GitOps, applique le dépôt ; il déchiffre les secrets par **SOPS et age**.
- L'API du cluster n'est joignable que par **tunnel privé** ; seule l'entrée HTTP des applications est publique.
- **L'agent n'a jamais accès au cluster** : ni jeton, ni compte, ni réseau. Flux n'applique que ce que l'approbation a laissé passer.
- De **un à trois nœuds** : ni Flux ni les manifestes ne changent, seulement les réplicas. **Jamais deux nœuds.**

---
## OpenBao : le gardien de la clé maîtresse

- Moteur **transit** : il enveloppe et désenveloppe des **clés de données** à la demande.
- Il **ne stocke aucune donnée applicative** et ne laisse jamais sortir la clé maîtresse.
- **Une clé de données par personne** : la détruire rend ses données illisibles partout, **sauvegardes comprises**. C'est l'effacement.
- Côté kit : un port **`Chiffreur`**, un adaptateur OpenBao en production, un adaptateur local pour les gates. La même suite passe sur les deux.
- Audit envoyé **hors machine** ; un déchiffrement anormal déclenche une alerte.

---
## CloudNativePG : les bases

- Un opérateur Kubernetes ; chaque base dans **son espace de noms**, séparée des applications.
- **Pas de multi-maître** : un principal et des répliques sur des nœuds distincts, bascule automatique et alertée.
- **Archivage continu des WAL** dans **une autre région** : restauration à un instant donné sans dépendre de la région de production.
- Une **sauvegarde trop vieille bloque la barrière** de déploiement.

> « CNCF » n'est pas une conformité : seules les preuves et la restauration testée en répondent.

---
## Keycloak : les identités

- Le fournisseur d'identité **des utilisateurs des SaaS** : **un realm par SaaS**.
- Le SaaS parle **OIDC** (code d'autorisation + PKCE) : il ne voit jamais de mot de passe, il vérifie des jetons.
- Il rattache ses données à **son propre identifiant**, associé au `sub`, **jamais au courriel**.
- Realms, clients et fédérations se déclarent **dans Git** (OpenTofu) ; sa base est une base CloudNativePG **à part**.
- Un second Keycloak, **de plateforme**, sert ceux qui administrent : FIDO2 pour les humains, jetons courts pour les machines.
- Effacer une personne = détruire sa clé **et** supprimer son compte Keycloak.

---
## Les applicatifs

Chaque SaaS reçoit, dans le cluster :

| Il a | Hérité de |
|---|---|
| son **espace de noms** | Flux, depuis le dépôt jugé conforme |
| sa **base** PostgreSQL | CloudNativePG |
| son **realm** et son client OIDC | Keycloak |
| ses **enveloppes** de clés | OpenBao |
| son **entrée HTTP** publique, et rien d'autre | le cluster |

Ce qui est commun (instance, opérateur, mises à jour, supervision) est porté **une fois**.

---
## La cible : trois zones

| Zone | Contient | Exposée |
|---|---|---|
| **1. Production** | les SaaS, leurs bases, le Keycloak des SaaS | par l'entrée HTTP seulement |
| **2. Confiance** | OpenBao, le Keycloak de plateforme, la supervision | non : tunnel privé et double authentification |
| **3. Hors ligne** | sauvegardes hors site, témoin externe, archive des preuves | le témoin seul, qui sonde |

- La production ne parle à la confiance **que pour demander**.
- La confiance n'écrit dans la production **que par la voie approuvée** (Flux).
- Ce qui fait foi en zone 3 est **en ajout seul**.

---
## Au démarrage : un seul cluster

Par économie, une **dérogation bornée** fait cohabiter les zones 1 et 2 sur **un seul cluster K3s à un nœud**, chacune dans son espace de noms.

Ce qui ne cohabite **jamais**, même pour économiser :

- la supervision et le cluster qu'elle surveille ;
- le Sluis exécutant et le cluster où vit OpenBao ;
- la zone 3 et le reste.

**Risque assumé, écrit** : un administrateur du cluster atteint tous ses espaces de noms. Un espace de noms isole des charges, pas des administrateurs.

---
## Puis plusieurs clusters : l'éclatement

Déclencheur : **le premier revenu**, jamais une date. Dans l'ordre :

1. Keycloak de plateforme et OpenBao sortent vers la **zone 2** (machine ou cluster de confiance) ;
2. le Sluis exécutant passe sur **son propre VPS** ;
3. le cluster de production passe à **trois nœuds** : la haute disponibilité de Keycloak devient effective.

Chaque migration est une mise en ligne comme une autre : approuvée, barrière rejouée, preuve au journal.

---
## Les mesures conservatoires, dès le premier jour

- **Noms DNS stables** pour les émetteurs de jetons : le `iss` ne change jamais.
- **Un espace de noms, un répertoire Git et une Kustomization Flux par future zone.**
- **NetworkPolicy fermées** par défaut, qui reproduisent les flux entre zones.
- **Des bases et des destinataires SOPS distincts** par zone.
- **Des étiquettes de nœud**, pour qu'au deuxième nœud la zone 2 s'y range.

> Éclater, c'est **pointer un autre cluster** sur le répertoire de la zone.

---
## Avant chaque migration : une restauration déchiffrée

1. Une **donnée témoin** est enveloppée avant l'instantané.
2. L'instantané (OpenBao, base Keycloak, secrets de la zone) est **restauré sur un environnement jetable**.
3. Le contrôle est un **déchiffrement, pas un démarrage** : la donnée témoin et une donnée réelle se désenveloppent, Keycloak émet un jeton vérifiable avec le même `iss`.
4. **Fail-closed** : sans restauration verte de moins de 24 heures, la barrière refuse.
5. La source reste en lecture seule jusqu'à la validation ; **gel** des rotations de clés pendant la fenêtre.

---
## Les paliers, du moins cher au plus complet

| Palier | Déclencheur | Ce qu'il apporte |
|---|---|---|
| **0** | maintenant | images par empreinte, SOPS + age, sauvegardes chiffrées, restauration testée chaque semaine, noyau Sluis |
| **1** | un SaaS ouvre des comptes | un Keycloak, un realm par SaaS, passkeys |
| **2** | un premier revenu | K3s à un nœud, Flux, CloudNativePG, OpenBao et Keycloak de plateforme dans le cluster |
| **3** | un revenu qui paie les machines | éclatement en plusieurs machines, seconde production éphémère, exercices de reprise |
| **4** | une charge ou un contrat | trois nœuds, Keycloak en haute disponibilité, CyFun Essential complet |

Chaque palier **tient seul** : si le suivant n'arrive jamais, celui-ci reste défendable.

---
## Alignement : k3d sur WSL, K3s chez OVHcloud

> **Décidé le 2026-11-29** (ADR d'alignement, accepté par le PO).

k3d fait tourner **K3s lui-même** dans Docker : sur le poste, c'est la **même distribution** que la production, pas une imitation.

| | Poste : **k3d sur WSL** | Production : **K3s chez OVHcloud** |
|---|---|---|
| Réconciliation | Flux, mêmes Kustomizations par zone | Flux |
| Bases | CloudNativePG, mêmes manifestes | idem, WAL dans une autre région |
| Clé maîtresse | OpenBao, **clé jetable** | OpenBao, déverrouillage par le KMS |
| Identités | Keycloak, mêmes realms, comptes de test | Keycloak, comptes réels |
| Secrets | SOPS + age, **clés temporaires** | SOPS + age, clés de production |
| Données | jamais de donnée réelle | données réelles |

---
## Ce que l'alignement apporte

1. **Le déploiement se répète avant d'être fait** : le dépôt jugé conforme est d'abord réconcilié par Flux sur k3d. Ce qui ne converge pas sur le poste ne part pas.
2. **L'éclatement se répète aussi** : k3d crée **plusieurs nœuds** et **plusieurs clusters** sur un même poste. On y joue le passage à trois nœuds et la sortie de la zone 2 vers un second cluster, et la restauration déchiffrée sur des clés jetables.
3. **Les vrais adaptateurs** : `Chiffreur` parle à un vrai OpenBao, l'application à un vrai Keycloak.

C'est la règle des gates étendue à la plateforme : **mêmes commandes sur le poste et en production**.

---
## Ce que le poste ne prouve pas

- Le durcissement de l'hôte, le chiffrement du disque.
- Le déverrouillage par le KMS, l'archivage dans une autre région.
- La latence réseau, et surtout la **capacité** : elle se mesure avec le noyau de Sluis, jamais en extrapolant depuis WSL.
- Une **version épinglée différente** (K3s, opérateurs) entre les deux substrats est un écart, écrit au registre.

**Sobriété** : un cluster k3d complet pèse sur le poste. On le lance pour répéter, puis on l'arrête et on le supprime.

---
## Ce que le projet fait dès le départ

Quel que soit le palier :

- parler **OIDC** dès qu'il a des comptes, derrière un port du kit ;
- **un identifiant interne par personne**, jamais le courriel ;
- le port **`Chiffreur`** avant le chiffrement (adaptateur sans effet au palier 0) ;
- **aucun secret dans le code**, des images par empreinte.

> L'arrivée de Keycloak, d'OpenBao ou d'un second cluster devient une affaire de **configuration**, pas de réécriture.

Les ADR de Sluis (dépôt public, `docs/adr/`) font foi.
