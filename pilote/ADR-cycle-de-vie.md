# ADR — Le pilote couvre tout le cycle de vie, et chaque signal le met sous le bon persona

- **Statut** : **proposé, à valider par le superviseur**
- **Date** : 2026-11-29
- **Périmètre** : `pilote/` (dispatcher, parcours, registre, arbitrage, adaptateurs), `skills/`

## Contexte

Le PO veut piloter, depuis l'UI Foyer, **tout le cycle de vie** d'un produit : de l'idée à la mise
en production, puis l'exploitation, les correctifs de sécurité, les mises à jour sans coupure,
l'export des données et, au décommissionnement, l'archivage légal. Il veut aussi que le pilote,
**selon le signal qui arrive**, s'instancie **sous le bon persona** et **prenne le bon skill** ;
et que le **cockpit** (l'UI Foyer qui suit plusieurs produits) reçoive ces signaux, instancie
lui-même le pilote, et montre toutes les instances, entre lesquelles on passe d'un clic. Le
cockpit tourne sur un poste de travail ou sur un VPS.

Avant cette décision, les quatre portes (`nouveau`, `rétrofit`, `release`, `exploitation`)
s'arrêtaient à l'exploitation ; rien ne couvrait la mise à jour progressive hors d'un hébergement
infogéré, ni l'export, ni la fin de vie. Les personas portaient chacun leur « Déclencheur », mais
aucun index ne disait au pilote lequel prendre.

## Décision

1. **Deux portes s'ajoutent**, Q0 passe de quatre à six réponses :
   - [`journeys/export.md`](journeys/export.md), porte **ponctuelle** (accès, portabilité,
     réversibilité, effacement), qui coexiste avec les autres ;
   - [`journeys/decommissionnement.md`](journeys/decommissionnement.md), qui **ferme les autres**,
     ouverte **seulement** par la décision écrite du PO.
2. **L'exploitation gagne la phase E1ter**, mise à jour progressive, skill
   [`../skills/deploiement-progressif.md`](../skills/deploiement-progressif.md).
3. **Trois skills s'ajoutent** : `export-donnees`, `decommissionnement`, `deploiement-progressif`.
4. **Un index de routage**, [`signaux.md`](signaux.md) : signal → porte et phase → persona →
   skill → rôle exécutable. On route sur le **type et la source déclarée**, jamais sur le contenu ;
   un signal inconnu n'est pas routé, il remonte au PO ; un ordre de passage règle les signaux
   simultanés. Le parcours reste la référence, l'index le suit.
5. **S'instancier sous un persona** veut dire, quel que soit le harnais : charger le persona et le
   skill, écrire les événements `role` et `skill` du journal, jouer la phase. Dans Claude Code, les
   personas qui n'ont pas de rôle exécutable sont joués par **un seul sous-agent générique**,
   `foyer-persona`, qui reçoit le persona et le skill à charger, plutôt qu'un sous-agent par
   persona (vingt et un, qui dériveraient des fichiers qu'ils recopient).
6. **Le cockpit instancie le pilote de lui-même** sur un signal d'une source authentifiée
   ([`signaux.md`](signaux.md), règle 5) : chaque instance est rattachée à la personne de garde
   qui en répond, ne passe aucun point irréversible, livre seulement quand tout est vert, et reste
   visible dans l'UI, où l'on passe d'une instance à l'autre. Une seule instance par produit en v0.
7. **L'ordre de fin de vie est imposé** par la protection des données par personne : restituer,
   archiver sous une clé distincte, prouver que l'archive se rouvre, puis détruire. La date de fin
   et la destruction sont deux points irréversibles, jamais automatisés.

## Alternatives écartées

- **Tout loger dans la porte `exploitation`** : la fin de vie ferme les autres portes et a ses propres
  irréversibles ; dans une porte « qui ne se ferme jamais », elle serait illisible.
- **Un sous-agent par persona** : vingt et un fichiers de plus, à tenir en phase avec les personas,
  pour un comportement que le sous-agent générique obtient en lisant le persona.
- **Laisser le contenu du signal choisir le persona** (un avis qui se dit « critique », une issue qui
  demande une action) : c'est donner la main à un texte externe.
- **Une base de données des signaux comme source de vérité** : le registre commité suffit, et
  reste lisible du PO. La file du cockpit n'est qu'un tampon, vidé dans le registre.
- **Plusieurs instances automatiques par produit dès la v0** : sur un même registre et un même
  workspace, elles se marcheraient dessus.

## Conséquences

- `parcours.md`, `BOOTSTRAP.md`, `README.md`, `MODE-D-EMPLOI.md`, `state.template.md`,
  `arbitrage.md` et `journeys/exploitation.md` sont mis à jour ; `opencode.json`, `AGENTS.md` et
  `CLAUDE.md` les référencent.
- Le registre gagne trois blocs : « Signaux » (avec les sources déclarées et le choix des
  instances automatiques), « Exports », « Cycle de vie ».
- Le cockpit doit tenir : réception authentifiée, routage par la table, lanceur d'agents isolés,
  file d'attente, liste des instances. Sa conception vit avec son code, pas dans le cœur.
- Les projets cibles gagnent, quand ils en ont l'usage, les gates `rolling`, `export`,
  `restauration-archive` et `destruction`. Leurs commandes vivent dans l'`AGENTS.md` du projet
  cible, comme les autres.
- Tout est **v0** : aucun produit n'a encore traversé ces portes.

## Points ouverts

- Les durées légales de conservation et de réponse : `[à compléter]` par le juriste et le DPO.
- Le nombre et le choix des détenteurs de la clé d'archive.
- Le relèvement du plafond d'une instance par produit, quand un premier produit en aura besoin.
- Le sous-agent `foyer-persona` n'a pas d'équivalent vérifié dans OpenCode : l'agent y lit le
  persona, comme il lit déjà les rôles.
