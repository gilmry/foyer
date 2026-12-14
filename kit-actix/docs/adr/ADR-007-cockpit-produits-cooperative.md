# ADR-007 — Le cockpit Foyer : tous les produits déployés et la coopérative depuis une seule UI

- **Statut** : **accepté par le superviseur le 2026-11-29**
- **Date** : 2026-11-28
- **Mise en œuvre** : v0 sur un poste dans `pilote/ui/cockpit/` du dépôt Foyer (#79, 2026-11-29) :
  points 5 et 6 (WSL), gates `cockpit-signaux` et `cockpit-bascule-pilote`, plus `cockpit-lanceur`,
  `cockpit-config` et `cockpit-file` ; puis le point 2, portefeuille, par l'en-tête machine du
  registre (conséquence ci-dessous), gates `cockpit-portefeuille` et `cockpit-couverture` (couverture
  lue dans les astreintes du poste). Restent : points 1, 3 et 4 (vue Coopérative, cercles, droits),
  le VPS, `cockpit-cloisonnement` et `cockpit-lecture-seule` complet.
- **Périmètre** : l'UI Foyer (ADR-005), puis `pilote/ui/` du dépôt Foyer
- **S'articule avec** : ADR-002 (protection par personne), ADR-005 (UI Foyer, journal
  d'événements), ADR-006 (cycle de vie complet par portes) ; personas et cercles de `personas/` ;
  `Gouvernance-emboitee.md` (PR #51 : TOGAF, Essential SAFe, Nexus, ITIL + SRE).

> Numérotation propre au kit-actix : à ne pas confondre avec l'ADR-007 de Sluis.

## Contexte

L'ADR-005 donne un poste de pilotage **pour un projet**, et l'ADR-006 lui fait parcourir tout le
cycle de vie d'**un** produit. Le PO veut davantage : un **cockpit** qui pilote **tous les produits
déployés** et **la coopérative** d'indépendants qui les tient.

Deux grains de la gouvernance emboîtée sont concernés :
- le **portefeuille** (Essential SAFe), c'est-à-dire plusieurs produits ;
- les **cercles**, c'est-à-dire qui tient quel rôle sur quel produit.

## Décision

### 1. Trois niveaux de vue, la même UI

```
Cockpit ─┬─ Portefeuille : tous les produits, leur santé, ce qui attend une décision
         ├─ Produit      : la frise du cycle de vie (ADR-006), le terminal, l'app, les journaux (ADR-005)
         └─ Coopérative  : les membres, les cercles, les astreintes, les arbitrages de chacun
```

On descend du portefeuille au produit d'un clic. Le niveau Produit est l'UI de l'ADR-005, inchangée.

### 2. Le portefeuille agrège, il ne décide pas

Chaque produit garde **sa source de vérité** : le registre d'état commité dans son dépôt. Le
cockpit **lit** les registres et les journaux d'événements de chaque produit, et les sondes
publiques. Il n'écrit jamais dans un registre : une action lance une commande Foyer dans le
terminal de l'agent de ce produit, comme dans l'ADR-005, ou instancie un pilote sur un signal
(point 5). Ce sont alors les **agents** qui écrivent, chacun dans le registre de son produit ; les
vues du cockpit restent en lecture seule, et le lanceur d'instances est sa seule pièce qui agit.

| Colonne | Source | Alerte quand |
|---|---|---|
| Porte et phase | registre | une porte est bloquée sur un rouge depuis plus d'un jour |
| Version en service et précédente | registre, bloc « Cycle de vie » | la version précédente n'est plus sur le serveur |
| Santé | sonde publique | le smoke public est rouge |
| Budget d'erreur | SLO du registre (E0) | le budget est épuisé, ce qui gèle les nouveautés |
| Vulnérabilités | plan de gestion des vulnérabilités | un délai de 7, 30 ou 90 jours est dépassé, ou sur le point de l'être |
| Arbitrages en attente | journal (`arbitrage`) | toujours affichés, avec le nom de qui doit trancher |
| Exports et décommissionnements | portes `export` et `decommissionnement` | une demande approche de son échéance légale |
| Archives légales | registre clos (D5) | une date de destruction approche |
| Coût et capacité | télémétrie du registre, abaque | la trajectoire sort de sa fourchette |
| Kit d'origine *(ajout du 2026-11-30, foyer#70)* | `kit-origine` de l'en-tête, journal `EVOLUTIONS.md` du projet comparé à celui du kit | un correctif de sécurité du kit n'est pas repris |

La priorisation entre produits (WSJF, capacité de la coopérative) s'affiche et se discute au
niveau Portefeuille. Elle s'inscrit dans le registre du produit concerné, par sa porte `release`.

### 3. La coopérative : qui tient quoi, sur quel produit

- **Membres** : les indépendants, chacun avec son identité, sa double authentification (#46) et ses
  propres agents. Un agent par pilote et par produit (ADR-005, point 4).
- **Cercles** : un membre tient un ou plusieurs rôles, ceux des `personas/` (sécurité, SRE, DPO,
  juriste, support…), sur un ou plusieurs produits. Le cockpit montre la couverture : un produit
  sans mainteneur sécurité ni astreinte SRE est **rouge** au portefeuille.
- **Astreintes** : un tableau de garde pour les rôles qui répondent à une échéance (SRE,
  mainteneur sécurité). Une alerte de santé ou de vulnérabilité va à la personne de garde.
- **Arbitrages par personne** : chaque membre voit les décisions qui l'attendent, tous produits
  confondus. Le PO d'un produit reste seul à trancher ses points irréversibles.

### 4. Droits : on ne voit que ce que l'on tient

- **Identité** : Keycloak pour la coopérative, ce qui revient à l'identité interne en OIDC déjà
  prévue. Les cercles deviennent des groupes, et un rôle par produit devient une permission.
- **Cloisonnement** : un membre ne voit au portefeuille que les produits où il tient un rôle. Le
  terminal d'un produit ne s'ouvre qu'à ceux qui y pilotent. Le niveau Coopérative est visible de
  tous les membres, sauf les données personnelles d'autrui.
- **Aucun secret de produit dans le cockpit** : il lit les dépôts avec un accès en lecture seule par produit,
  gardé dans OpenBao. Les jetons de déploiement et des modèles restent chez chaque produit et
  chaque pilote, comme le veut la règle « ni jeton, ni mot de passe, ni nom de compte dans un
  registre ». Les clés age de production et d'archive n'y entrent jamais. Le cockpit ne garde,
  dans OpenBao, que les secrets de vérification des webhooks entrants ; le jeton de modèle d'une
  instance est celui de la personne qui en répond, remis en mémoire au lancement, jamais stocké.
- **Données des membres** : ce sont des données personnelles, protégées par personne (ADR-002). Un
  membre qui quitte la coopérative exerce son droit à l'effacement par la porte `export`, puis par
  crypto-shredding, ses rôles étant d'abord réattribués.

### 5. Un signal arrive : le cockpit instancie le pilote, et l'UI montre toutes les instances

Le cockpit n'attend pas qu'un humain tape une commande. Son API reçoit les signaux des sources
déclarées par chaque produit et **instancie un pilote** sous le bon persona, avec le bon skill.
Le routage est celui du cœur (`pilote/signaux.md` du dépôt Foyer, règles 1 à 5) : le cockpit ne
le recopie pas, il l'applique.

```
source déclarée ──signé──▶ POST /api/signaux ──▶ routage (type + source, jamais le contenu)
                                                   │ hors table : question au PO, rien d'instancié
                                                   ▼
                                    instance de pilote = conteneur d'agent
                                    (produit, porte · phase, persona, skill, harnais,
                                     personne de garde qui en répond)
                                                   │ journal .foyer/evenements.jsonl
                                                   ▼
                     GET /api/pilotes  ·  SSE /api/evenements  ──▶  UI : liste des pilotes
```

- **`POST /api/signaux`** : la source est authentifiée (webhook signé par produit, secret dans
  OpenBao, ou relève faite par le cockpit). Signature fausse ou source inconnue : 401 et une ligne
  au journal, aucune instance.
- **Une instance de pilote** : un conteneur d'agent par signal routé, isolé comme à l'ADR-005
  (workspace limité au projet, ni socket Docker, ni `$HOME` de l'hôte), lancé avec le persona et
  le skill. Elle est **rattachée à la personne de garde** pour ce persona et ce produit, ou au PO :
  c'est elle qui en répond, c'est à elle que vont les arbitrages, et c'est son jeton de modèle qui
  sert.
- **Limites** : une instance automatique ne passe aucun point irréversible et n'ouvre jamais un
  décommissionnement ; elle livre comme le pilote manuel, seulement quand les gates bloquants sont
  verts. **Une instance par produit** en v0 (même registre, même workspace) ; les signaux qui
  arrivent pendant ce temps attendent dans la file du cockpit, simple tampon dans l'ordre de
  passage du cœur, et la prochaine instance les inscrit au registre.
- **`GET /api/pilotes`** : les instances visibles du membre (cloisonnement du point 4), avec pour
  chacune le produit, la porte et la phase, le persona, le skill, le harnais, qui en répond,
  l'état (au travail, en attente d'arbitrage, terminée) et depuis quand.
- **L'UI** affiche ces instances en **liste de pilotes**, mise à jour par SSE. Un clic **passe d'un
  pilote à l'autre** : le niveau Produit se recharge sur cette instance (son terminal ttyd, sa frise
  du cycle de vie, sa carte persona et skill, ses gates, l'application et ses journaux). Le
  terminal d'une instance ne s'ouvre qu'à la personne qui en répond et aux membres qui pilotent ce
  produit. Quitter un pilote ne l'arrête pas ; l'arrêter est un bouton à part, réservé à qui en
  répond.
- Une instance lancée à la main (`/foyer`, `/foyer-next`) apparaît dans la même liste : l'UI ne
  distingue l'automatique du manuel que par l'origine affichée.

### 6. Hébergement : un poste WSL ou un VPS, le même cockpit

Le cockpit est lui-même un produit Foyer : il passe par les portes, a ses gates et son SLO. Il se
livre **à l'identique** (même composition de conteneurs : Traefik, UI Foyer, lanceur
d'instances, proxy de socket en lecture seule pour les journaux) sur deux substrats :

| | **WSL** (poste d'un membre) | **VPS** (serveur de la coopérative) |
|---|---|---|
| Pour qui | un membre seul, ou la démonstration | toute la coopérative, depuis internet |
| Entrée | Traefik sur `127.0.0.1`, CA de test | Traefik public, certificats ACME |
| Authentification | identité locale, un seul membre | Keycloak, **double authentification obligatoire** (#46) et passage du pentester avant toute ouverture |
| Signaux | relève par le cockpit (il va chercher), aucun port ouvert | webhooks signés vers `POST /api/signaux`, ou relève |
| Instances de pilote | conteneurs Docker de la distribution WSL, en priorité basse, peu à la fois : la machine sert aussi au travail du membre ; disque surveillé | conteneurs du VPS, une instance par produit et un plafond global, à dimensionner par l'abaque coût-capacité |
| Données | volumes dans le système de fichiers Linux de la distribution, jamais sous un disque Windows monté | volumes chiffrés, sauvegardes hors du VPS |
| Convergence | le poste n'est pas convergé par IaC ; ce qui compte est la composition versionnée | durcissement et configuration par la boucle de convergence (`convergence-iac`), mise à jour progressive du cockpit lui-même |
| Disponibilité | quand le poste est allumé : les signaux attendent leur relève chez leur source | continue, avec une sonde de santé et un SLO |

- On passe de l'un à l'autre **sans rien changer au cœur** : seules changent l'entrée (adresse,
  certificats), l'authentification et le mode de réception des signaux, déclarés dans un fichier
  d'environnement local du cockpit, ignoré par git.
- Un VPS est un hébergement que l'on administre : il relève de la convergence, pas du skill
  d'hébergement infogéré. Sluis pourra le remplacer plus tard.
- Dans les deux cas : **jamais sur le même hébergeur que les produits qu'il pilote**, pour qu'une
  panne de l'hébergeur n'aveugle pas le cockpit. Le WSL le respecte de fait.
- Ni jeton de modèle, ni jeton de déploiement sur le VPS en clair : chaque instance reçoit celui de
  la personne qui en répond, en mémoire, par SOPS ou OpenBao.

## Alternatives écartées

- **Une base centrale de l'état des produits** : cela ferait une deuxième source de vérité, qui
  dériverait des registres commités. Le cockpit relit les registres à la place.
- **Un cockpit qui agit directement** (redéployer, détruire, par l'API de l'hébergeur) : il
  concentrerait tous les secrets en un point, et contournerait les gates et les arbitrages du
  pilote.
- **Un outil de gestion de projet du marché** pour la coopérative : il ne lit ni les gates ni les
  registres. La preuve outillée, qui distingue la coopérative d'une ESN, y serait perdue.

## Conséquences

- Le back FastAPI de l'UI gagne :
  - un **collecteur** par produit (lecture du registre, des événements et de la sonde) ;
  - les routes `/api/portefeuille`, `/api/cooperative`, `/api/arbitrages?pour=moi`,
    `POST /api/signaux` et `GET /api/pilotes` ;
  - un **lanceur d'instances** (conteneurs d'agent), qui est la seule pièce du cockpit à pouvoir
    créer un conteneur : il tourne à part, derrière un proxy qui n'autorise que la création et
    l'arrêt d'agents à partir d'une image fixée ;
  - un modèle Membre, Cercle, Astreinte, protégé par personne.
- Le registre d'état gagne un en-tête stable, lisible par machine (porte, phase, version, SLO,
  échéances), sans rien de secret. Il s'ajoute à `pilote/state.template.md`.
- Gates : `cockpit-cloisonnement` (un membre ne voit ni n'ouvre un produit qu'il ne tient pas),
  `cockpit-lecture-seule` (le collecteur et les vues n'ont aucun droit d'écriture sur un dépôt ; seuls
  les agents instanciés écrivent, chacun dans son produit), et
  `cockpit-couverture` (un produit sans rôle tenu passe au rouge), `cockpit-signaux` (un signal
  non signé ou hors table n'instancie rien ; un signal routé instancie le bon persona et le bon
  skill, visible dans `/api/pilotes`), `cockpit-bascule-pilote` (passer d'une instance à l'autre
  dans l'UI recharge le bon terminal, et un membre n'ouvre pas celui d'un produit qu'il ne tient
  pas).

## Amendement du 2026-11-30 : accès à distance par réseau privé (#88)

Le PO veut prendre la main depuis n'importe où, en HTTPS, avec un terminal. Décidé :
- **depuis le poste** (WSL), pas encore le VPS ;
- **par Tailscale** (`serve`), un réseau privé : aucun port ouvert sur internet, jamais Funnel ;
- **une console** à côté des pilotes : un terminal en conteneur, avec les dépôts montés, sans socket
  Docker ni dossier personnel de l'hôte.

Écarté : un tunnel Cloudflare avec contrôle d'accès (adresse publique, un tiers qui termine le
HTTPS) ; Traefik public avec Authelia (port 443 ouvert, le plus exposé). Le second facteur (#46) et
Keycloak restent le préalable à **toute adresse publique**. Le réseau privé n'est pas une identité :
qui tient un appareil relié tient la page, et les terminaux gardent leur mot de passe.

## Points ouverts

- Facturation et répartition du revenu entre membres : hors de cet ADR, à cadrer avec le juriste
  contrats et les statuts de la coopérative. `[à compléter]`.
- Gouvernance de la coopérative (admission, vote) : visible dans le cockpit ou ailleurs ?
- Produits hors Foyer (pas de registre) : visibles seulement par leur sonde, ou exclus ?
- Fournisseur et juridiction du VPS (données des membres, journaux des agents) : avec le DPO.
- Bascule WSL → VPS d'un cockpit en service : on reprend ses données ou on repart à neuf ?
- Seuils d'alerte du portefeuille : valeurs par défaut ci-dessus, à recaler au premier mois.
