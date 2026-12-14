# ADR — Une seule pile, deux substrats : k3d sur le poste, K3s en production

- **Statut** : **accepté par le PO le 2026-11-29**
- **Date** : 2026-11-29
- **Périmètre** : [`depot-cible-sluis.md`](depot-cible-sluis.md) (section « Alignement du poste et de la production »), le gate `k8s` des kits, le deck « Sluis, la plateforme K3s »
- **S'articule avec** : [`gates.md`](gates.md) (mêmes commandes en local et en CI), [`convergence-iac.md`](convergence-iac.md) (état observé), l'ADR-004 du kit Actix (Kubernetes par zone, cluster k3d jetable) ; côté Sluis, l'ADR qui pose la même décision pour la plateforme.
- **Irréversible** : non. Changer d'outil de poste (kind, minikube) ne touche ni aux manifestes ni à la production ; seul le gate `k8s` change de commande de création.

## Contexte

La production visée par Sluis est un **K3s** chez OVHcloud, réconcilié par **Flux**, découpé en zones, avec OpenBao, CloudNativePG et Keycloak. Le poste de travail est un **WSL**. Le gate `k8s` du kit Actix monte déjà un cluster **k3d** jetable et y joue les zones, le réseau fermé, l'effacement et la reconstruction depuis une clé age (ADR-004 du kit).

Rien, pourtant, ne disait que ce choix valait **règle** : que le poste fait tourner la **même distribution** que la production, avec les mêmes manifestes, et que ce qui ne converge pas sur le poste ne part pas. Sans cette règle, chaque projet pouvait prendre un autre outil local, et l'écart entre « ça marche chez moi » et la production redevenait invisible.

## Décision

1. **Le poste fait tourner K3s par k3d, à la version épinglée de la production.** k3d n'imite pas K3s : il le lance dans des conteneurs Docker. La version de K3s et celles des opérateurs (CloudNativePG, OpenBao, Keycloak, Flux) sont **les mêmes** des deux côtés, lues dans un seul fichier de versions.
2. **Mêmes manifestes, même réconciliation.** Le dépôt jugé conforme par Sluis est d'abord réconcilié par Flux sur k3d, avec les mêmes Kustomizations par zone. **Un manifeste qui ne converge pas sur le poste ne part pas en production.** C'est la règle des gates étendue à la plateforme.
3. **Les vrais adaptateurs, sur des secrets jetables.** Sur le poste, l'application parle à un vrai OpenBao et à un vrai Keycloak ; les clés (age, déverrouillage d'OpenBao) sont **temporaires** et créées pour la répétition. Jamais une clé de production ni une donnée réelle sur le poste.
4. **L'éclatement se répète avant d'être fait.** k3d crée plusieurs nœuds et plusieurs clusters sur un même poste : le passage à trois nœuds, la sortie d'une zone vers un second cluster et la restauration déchiffrée se jouent d'abord là.
5. **Ce que le poste ne prouve pas est nommé, et prouvé ailleurs** : durcissement de l'hôte, chiffrement du disque, déverrouillage par le KMS, archivage dans une autre région, latence, **capacité**. La capacité se mesure avec le noyau de Sluis (test de charge), jamais en extrapolant depuis WSL.
6. **Un écart de version est un écart.** Une version épinglée différente entre poste et production s'écrit au registre, et l'arbitre de promotion la voit avant de décider.
7. **Sobriété.** Le cluster k3d est jetable : créé pour répéter, détruit à la fin, sous le même verrou que les gates lourds.

## Options écartées

- **kind ou minikube** : ce sont d'autres distributions que K3s (autre contrôleur d'entrée, autre stockage local, autre réseau). Ce qui passe dessus ne passe pas forcément sur K3s.
- **Un cluster de recette partagé chez l'hébergeur** : il coûte en continu, il n'est jamais neuf, et il ne se détruit pas à chaque répétition.
- **Pas de cluster sur le poste** (manifestes validés seulement à la syntaxe) : la convergence réelle ne s'observe qu'en production, trop tard.

## Conséquences

- Le gate `k8s` d'un projet cible **est** la répétition du déploiement : sa commande crée le cluster k3d à la version épinglée, réconcilie, joue le smoke, puis détruit.
- Le fichier de versions devient une source unique, partagée par le gate et par la production.
- Le poste a besoin de Docker, k3d, kubectl, kustomize, helm et Flux ; un cluster complet pèse plusieurs gigaoctets de mémoire et se lance à la demande, pas en continu.
- **Écart actuel, nommé** : le gate `k8s` du kit Actix applique aujourd'hui les zones par `kustomize` et `kubectl`, pas encore par Flux (point ouvert de son ADR-004). Le §2 est la cible ; tant qu'il n'est pas atteint, la réconciliation par Flux reste non prouvée.
- Les points du §5 restent des preuves de production : ils ont leur propre gate, ou ils restent marqués non prouvés.

---

*Décision de méthode tenue par l'Architecte Solution. Dérivé du Manifeste Maury (CC BY-SA 4.0).*

---

## Amendement du 2026-12-14 : le Kubernetes managé en production

- **Statut** : **accepté par le PO le 2026-12-14** (« tout est accepté »). Pendant de Sluis ADR-049 (gilmry/sluis#117) et de
  Kongruenz ADR-021 (gilmry/Kongruenz#1).
- **Décision du PO du 2026-12-14** : la production d'un SaaS passe d'un K3s natif à un **Kubernetes
  managé d'OVHcloud** ; il ne reste que Helm et Kustomize. Le RGPD passe avant l'éclatement des
  zones ; Keycloak et OpenBao de plateforme ferment la marche.

1. **Paliers de substrat**, chacun ouvert par un événement : poste k3d ; VPS k3d (données
   fictives) ; VPS K3s à un nœud, seulement pour un client qui veut son propre serveur ; Kubernetes
   managé, zones regroupées en espaces de noms (premier contrat) ; **palier RGPD** avant la première
   donnée réelle ; éclatement des zones ; Keycloak de plateforme ; OpenBao de plateforme ; haute
   disponibilité. Dev, staging et production restent trois instances des mêmes manifestes à chaque
   palier.
2. **Le § 1 devient** : le poste fait tourner k3d à la version de Kubernetes épinglée de la
   production. **Écart de distribution, nommé** (§ 6) : le Kubernetes managé n'est pas K3s (entrée,
   stockage, Load Balancer). Compensation : une surcouche Kustomize `k8s-manage` par projet, et
   l'instance `staging` sur le cluster managé lui-même. Rien ne part en production sans y avoir
   convergé.
3. **Le § 5 change de contenu** : le durcissement de l'hôte et du plan de contrôle passe chez
   l'hébergeur ; restent au projet RBAC, NetworkPolicies, Pod Security `restricted`, API restreinte
   par adresse, secrets hors d'etcd. Le chiffrement d'etcd au repos et l'accès de l'hébergeur au plan
   de contrôle se demandent par écrit avant toute donnée réelle.
4. **Le § 3 reste vrai pour le poste**, avec une nuance : un projet sans comptes partagés ni
   chiffrement par personne n'a pas besoin de Keycloak ni d'OpenBao pour son gate `k8s` ; ses secrets
   sont chiffrés par SOPS et age. Un projet dont le domaine **est** une identité ou une signature les
   embarque comme briques de son application.
