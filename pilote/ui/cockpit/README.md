# Cockpit Foyer v0 — un signal fait naître un pilote

Le cockpit suit plusieurs produits à la fois. Une source déclarée lui envoie un signal ; il le
route par la table de [`../../signaux.md`](../../signaux.md) (règle 2), sur le type et la source,
jamais sur le contenu, et **instancie un pilote** sous le persona et avec les skills que la table
désigne (règle 5). La page montre toutes les instances ; un clic passe de l'une à l'autre et charge
son terminal. Au-dessus, le **portefeuille** montre chaque produit d'après son registre. Décision : ADR-007 de kit-actix (`kit-actix/docs/adr/ADR-007-cockpit-produits-cooperative.md`).

Cette v0 tourne **sur un poste** (WSL), pour un membre, page liée à `127.0.0.1`.

## Les pièces

| Service | Ce qu'il fait | Ce qu'il ne peut pas faire |
|---|---|---|
| `api` (FastAPI) | reçoit les signaux signés, relève les sondes, route, tient la file, rend la liste des pilotes et le portefeuille | voir le socket Docker, écrire dans un dépôt (montés en lecture seule) |
| `lanceur` | démarre ou arrête le conteneur d'agent d'un produit ; refait lui-même le routage et écrit l'ordre de l'instance | créer, supprimer ou ouvrir un conteneur : son proxy ne laisse passer que `start` et `stop` |
| `socket-lecture`, `socket-lanceur` | proxys du socket Docker : lecture de l'état ; démarrage et arrêt seuls | tout le reste de l'API Docker |
| `page` (nginx) | la page, l'API et le terminal de chaque instance sur une seule origine | — |
| `cockpit-agent-<produit>` | **un conteneur d'agent par produit**, déclaré d'avance et créé arrêté ; l'image de l'atelier du kit-actix | joindre le socket ; recevoir le texte du signal |

Une instance démarre ainsi :

1. le lanceur écrit `etat/ordres/<produit>/ordre.json` : produit, type, source, référence, porte et
   phase, personas, skills, rôle, qui en répond, harnais. Rien que des valeurs de forme fermée ;
2. l'agent démarre, valide l'ordre (`instance/consigne.mjs`), écrit ses événements `role` puis
   `skill` dans le journal du produit (`harness/evenement.sh`, s'il existe), et ouvre son terminal
   sous `/pilotes/<produit>/terminal` ;
3. à la première connexion au terminal, le harnais reçoit la consigne tirée de l'ordre ; les
   connexions suivantes reprennent la conversation.

**Qui en répond** : la personne de garde du premier persona (`astreintes` de `produits.json`), à
défaut le PO du produit.

**Une instance à la fois par produit** : un second signal attend dans la file du cockpit, rangé par
le rang de la table (règle 4), puis par ancienneté. La file passe dès que le produit est libre.

**Ce que le cockpit n'instancie jamais** : les lignes de rang « — » (ouvertes par le PO ou par le
parcours). Une source ne peut pas les déclarer : la configuration est refusée. Un type que la
source ne déclare pas devient une question au PO, sans instance.

## Le portefeuille

La page s'ouvre sur le portefeuille : une ligne par produit, un clic descend à son pilote. Le
collecteur (`app/portefeuille.py`) lit, dans le dépôt monté en lecture seule, le registre du produit
(`PROJET.md`, `RELEASE.md` ou `RETROFIT.md`) et **n'en lit que le bloc « En-tête machine »** du
gabarit (`pilote/state.template.md`), que le pilote tient à jour dans le même commit que le reste.
Il n'en rend que des valeurs de forme fermée : jamais la prochaine action, la question d'un
arbitrage, le journal ou un nom du tableau des rôles.

| Colonne | Lu dans | Alerte quand |
|---|---|---|
| Porte · phase | en-tête | — |
| Gates rouges | en-tête (`gates-rouges`, `rouge-depuis`) | rouge depuis plus de `COCKPIT_SEUIL_ROUGE_JOURS` (1) |
| Version | en-tête | `precedente-sur-serveur: non` |
| Sonde | relève du cockpit | rouge |
| Arbitrages | journal `.foyer/evenements.jsonl` ; qui tranche : le PO de `produits.json` | toujours affichés |
| Couverture | `astreintes` de `produits.json` | en exploitation, sans `mainteneur-securite` ou `platform-engineer` |
| Échéances | en-tête | correctif ou export dans `COCKPIT_SEUIL_ECHEANCE_JOURS` (7), destruction d'archive dans `COCKPIT_SEUIL_DESTRUCTION_JOURS` (30) |
| Budget d'erreur | en-tête | `epuise` |
| Kit | en-tête (`kit-origine`) ; journal `EVOLUTIONS.md` du projet comparé à celui du kit dans Foyer | un correctif 🔒 du kit non repris (alerte `correctif-kit`) ; les évolutions ➕ et ⚠️ non reprises sont comptées, sans alerte |

Un dépôt sans registre, ou avec deux, est nommé tel quel : le cockpit ne choisit pas. Une valeur
renseignée mais hors forme lève l'alerte « en-tête hors forme », avec le nom de la clé seulement.
Les seuils sont ceux de l'ADR-007, à recaler au premier mois. Aucune durée légale n'y est écrite :
les échéances viennent du registre.

## Lancer

```bash
cp pilote/ui/cockpit/produits.example.json pilote/ui/cockpit/produits.json   # puis l'adapter
bash pilote/ui/cockpit/lancer.sh               # → http://127.0.0.1:3100/ et ta console, /console/
bash pilote/ui/cockpit/lancer.sh --tailscale   # idem, plus l'accès à distance (ci-dessous)
bash pilote/ui/cockpit/lancer.sh --arreter
```

Sans `TTYD_USER` ni `TTYD_PASS`, `lancer.sh` tire un mot de passe une fois et le garde dans
`etat/terminal.env` (0600, ignoré par git) : à lire soi-même. Ce sont les identifiants de ta console
et des terminaux des instances.

## Ta console et l'accès à distance (#88)

**La console** (service `console`) est TON terminal, à côté des pilotes : ttyd sur une session tmux
nommée `foyer`, que l'on retrouve d'un appareil à l'autre. Le lien « Ma console » de la page l'ouvre.
On y lance Claude Code (`claude`, connexion une seule fois, gardée dans le volume de la console),
`/foyer`, git, les scripts légers.

- **Ce qu'elle voit** : les dépôts, chacun à son chemin d'hôte : Foyer, son dépôt principal s'il est
  un worktree, chaque produit de `produits.json`, et `COCKPIT_CONSOLE_PROJETS`, le dossier où naissent
  les nouveaux projets « à côté de Foyer ». Hors de ces dossiers, ce qu'on écrit disparaît avec le
  conteneur. La racine, `/home` et le dossier personnel entier sont refusés.
- **Ce qu'elle ne voit pas** : le socket Docker (il ferait d'elle un root du poste), donc pas de
  gates ; le dossier personnel de l'hôte (clés ssh, jetons d'autres projets).
- **Sortie réseau** : ouverte, comme la tienne (fournisseur du modèle, npm, GitHub).

**L'accès à distance** (service `acces`, `--tailscale`) : Tailscale `serve` rend la page en HTTPS à
`https://foyer.<ton réseau>.ts.net/`, pour tes seuls appareils reliés à ton réseau Tailscale.
**Aucun port n'est ouvert sur internet** et Funnel n'est jamais activé. Le nœud tourne en espace
utilisateur, sans capacité, en lecture seule ; son identité est dans le volume `cockpit-tailscale`.

1. `bash pilote/ui/cockpit/lancer.sh --tailscale` : la première fois, il affiche un lien de
   connexion à ouvrir soi-même (pas de clé dans un fichier) et l'attend 15 minutes. Le service
   d'accès, lui, abandonne une connexion interactive au bout d'une minute : `lancer.sh` l'arrête et
   relie le nœud par un conteneur d'un coup sur le même volume. L'identité y reste ensuite.
2. Dans la console d'administration Tailscale : activer **MagicDNS** et les **certificats HTTPS** ;
   exiger le second facteur du compte qui sert à se connecter.
3. Sur le téléphone ou le portable : l'application Tailscale, même compte.

Constaté par le PO le 2026-11-30 : page et console ouvertes en HTTPS par Tailscale.

**Si la page ne s'ouvre pas** :
- un autre VPN avec coupe-circuit (« kill switch ») sur l'appareil bloque les adresses Tailscale
  (`100.x`) : Windows refuse la connexion (« Bad access »). Le couper, ou en exclure Tailscale par
  le *split tunneling* ;
- le DNS sur HTTPS du navigateur (Firefox) ne connaît pas les noms `.ts.net` : ajouter `ts.net` en
  exception ;
- sur le poste lui-même, `http://127.0.0.1:3100/` suffit.

Le poste doit être allumé et Windows éveillé. Toute adresse **publique** (sans Tailscale) reste
soumise au second facteur (#46).

`produits.json`, `compose.produits.yml` (généré), `etat/` et `secrets.sops.env` sont propres au
poste et ignorés par git. Secrets, déchiffrés en mémoire par SOPS ou pris dans l'environnement :
`TTYD_USER`, `TTYD_PASS`, `CLAUDE_CODE_OAUTH_TOKEN` (celui de la personne qui en répond), et
`SIGNAL_<PRODUIT>_<SOURCE>`, 32 caractères au moins, pour chaque source qui pousse ses signaux.

## Envoyer un signal

```
POST /api/signaux
X-Foyer-Produit: <produit>
X-Foyer-Source: <source déclarée>
X-Foyer-Horodatage: <secondes depuis l'époque Unix>
X-Foyer-Signature: sha256=<HMAC-SHA-256 de « horodatage.corps » sous le secret de la source>

{"type": "doleance", "reference": "issue-42"}
```

Seuls `type` et `reference` sont lus. Le reste du corps (texte d'une issue, d'un avis) n'est ni
gardé, ni transmis à l'agent. Une signature fausse, un horodatage de plus de cinq minutes ou une
source inconnue rendent 401, sans instance. Une source déclarée avec `releve` (une URL de sonde)
est relevée par le cockpit lui-même : le passage au rouge émet un `sonde-rouge`.

## Les gates

```bash
bash pilote/ui/cockpit/tests/e2e-cockpit.sh
```

Deux produits jetables, agents en `AGENT_HARNAIS=shell` : aucun modèle, aucun jeton.

| Gate | Ce qu'il prouve |
|---|---|
| `cockpit-config` | une source ne déclare pas un type du PO ; image d'agent hors liste et dépôt sous `/mnt` refusés |
| `cockpit-signaux` | non signé, mal signé, trop vieux, source inconnue : 401 ; type hors source : question au PO ; routé : persona, skills et personne de garde de la table, événements `role` puis `skill`, texte du signal absent de l'état et du conteneur ; second signal en file ; sonde relevée rouge instanciée |
| `cockpit-lanceur` | ni création, ni exec, ni image, ni suppression par le proxy du lanceur ; l'API sans socket, en lecture seule sur les dépôts, sans accès au proxy |
| `cockpit-bascule-pilote` | dans Chromium : un clic charge le terminal du bon produit, un bouton écrit dans le terminal affiché et lui seul |
| `cockpit-file` | un arbitrage ouvert se voit ; l'arrêt exige l'en-tête du cockpit ; la file passe à l'arrêt |
| `cockpit-portefeuille` | gabarit vierge : aucune alerte ; registre rempli : ses alertes ; absent et ambigu nommés ; le texte piégé dans les champs libres d'un registre ne sort ni par l'API, ni dans l'état, ni sur la page ; un clic sur une ligne descend au pilote |
| `cockpit-portefeuille` (kit) | essai-b, parti de kit-php, n'a pas repris un correctif ni une amélioration : comptés (1 et 1), alerte `correctif-kit`, montrés dans la page ; le texte d'une entrée du journal ne sort pas |
| `cockpit-console` (`tests/e2e-console.sh`) | sans identifiants ou avec un mauvais mot de passe, 401 ; git sur Foyer (worktree) et sur le produit ; ni socket Docker, ni dossier personnel de l'hôte ; une seconde connexion retrouve la session tmux de la première ; la page vit sans la console ; seul `127.0.0.1` est publié, l'accès ne publie rien, pas de Funnel. **Ne prouve pas** l'accès HTTPS réel par Tailscale (compte de la personne) |
| `cockpit-couverture` | un produit en exploitation sans mainteneur sécurité est rouge ; avant l'exploitation, la couverture n'est pas exigée |

## Écarts avec l'ADR-007, nommés

- **Un seul membre, sans authentification de la page** : la page et l'API sont liées à
  `127.0.0.1`, ou à ton réseau Tailscale (#88) ; seuls les terminaux ont leur mot de passe (ttyd).
  Le réseau privé fait barrière, pas encore une identité. Keycloak, les cercles et le
  cloisonnement (`cockpit-cloisonnement`) viennent avec le VPS. L'arrêt d'une instance n'est protégé que contre une requête d'un site tiers (en-tête propre).
- **Ni vue Coopérative, ni cercles** : la couverture se lit dans les `astreintes` de `produits.json`,
  pas encore dans un modèle Membre, Cercle, Astreinte. Le portefeuille n'a ni coût et capacité, ni
  priorisation WSJF : le registre n'en porte pas encore la source.
- **Polling toutes les deux secondes**, pas de SSE.
- **Fin d'une instance** : elle s'arrête par le bouton, pas encore d'elle-même quand la phase rend.
- **Le proxy du lanceur** permet `start` et `stop` sur n'importe quel conteneur du poste ; c'est le
  code du lanceur qui se limite aux `cockpit-agent-<produit>`.
- **Un vrai tour de modèle n'est pas prouvé** : les gates jouent un shell. Une instance Claude Code
  reçoit la consigne en premier message ; son déroulé reste à observer sur un produit réel.
