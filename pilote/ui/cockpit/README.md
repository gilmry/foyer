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
bash pilote/ui/cockpit/lancer.sh               # → http://127.0.0.1:3100/
bash pilote/ui/cockpit/lancer.sh --arreter
```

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
| `cockpit-couverture` | un produit en exploitation sans mainteneur sécurité est rouge ; avant l'exploitation, la couverture n'est pas exigée |

## Écarts avec l'ADR-007, nommés

- **Un seul membre, sans authentification de la page** : la page et l'API sont liées à
  `127.0.0.1` ; seuls les terminaux ont leur mot de passe (ttyd). Keycloak, les cercles et le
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
