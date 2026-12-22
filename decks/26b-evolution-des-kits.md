---
titre: L'évolution des kits, de trois squelettes à trois kits au même niveau
resume: De septembre à décembre 2026, comment kit-fastapi, kit-php et kit-actix sont passés de squelettes à des kits sécurisés et nivelés entre eux, et comment un projet dérivé suit ce mouvement.
sources: KITS.md, kit-fastapi/EVOLUTIONS.md, kit-php/EVOLUTIONS.md, kit-actix/EVOLUTIONS.md, kit-fastapi/harness/ci.sh, kit-php/harness/ci.sh, kit-actix/harness/ci.sh, pilote/ADR-evolution-des-kits.md, pilote/kit-depuis.sh, kit-php/docs/adr/ADR-004-seconde-barriere.md, ROADMAP.md
---
# L'évolution des kits

De trois squelettes en septembre à trois kits **au même niveau de sécurité** en décembre 2026.

---
## La CI de chaque kit rejoue quatre à six fois plus d'étapes

<figure class="evo" style="margin:0">
<style>.evo{--a:#257de0;--b:#f47230;--c:#00b894}@media (prefers-color-scheme:dark){.evo{--a:#338ced;--b:#e76624;--c:#00a888}}.evo svg{width:100%;height:auto;max-height:46vh;display:block}.evo text{font:13px system-ui,sans-serif;fill:var(--doux)}.evo text.n{fill:var(--texte);font-weight:600}.evo .pt{stroke:var(--fond);stroke-width:2}.evo .hit{fill:transparent}</style>
<svg viewBox="0 0 960 285" role="img" aria-label="Étapes rejouées par harness/ci.sh dans chaque kit, du 8 septembre au 22 décembre 2026">
<line x1="50" x2="785" y1="250.0" y2="250.0" stroke="var(--bord)"/><text x="40" y="254.0" text-anchor="end">0</text>
<line x1="50" x2="785" y1="190.0" y2="190.0" stroke="var(--bord)"/><text x="40" y="194.0" text-anchor="end">10</text>
<line x1="50" x2="785" y1="130.0" y2="130.0" stroke="var(--bord)"/><text x="40" y="134.0" text-anchor="end">20</text>
<line x1="50" x2="785" y1="70.0" y2="70.0" stroke="var(--bord)"/><text x="40" y="74.0" text-anchor="end">30</text>
<text x="50.0" y="272" text-anchor="middle">8 sept.</text>
<text x="547.0" y="272" text-anchor="middle">18 nov.</text>
<text x="631.0" y="272" text-anchor="middle">30 nov.</text>
<text x="729.0" y="272" text-anchor="middle">14 déc.</text>
<text x="785.0" y="272" text-anchor="middle">22 déc.</text>
<polyline fill="none" stroke="var(--a)" stroke-width="2" stroke-linejoin="round" points="50.0,214.0 547.0,196.0 631.0,130.0 729.0,118.0 785.0,40.0"/>
<polyline fill="none" stroke="var(--b)" stroke-width="2" stroke-linejoin="round" points="50.0,208.0 547.0,202.0 631.0,178.0 729.0,130.0 785.0,70.0"/>
<polyline fill="none" stroke="var(--c)" stroke-width="2" stroke-linejoin="round" points="50.0,208.0 547.0,202.0 631.0,184.0 729.0,178.0 785.0,70.0"/>
<g><title>kit-actix, 8 sept. : 6 étapes</title><circle class="pt" cx="50.0" cy="214.0" r="5" fill="var(--a)"/><circle class="hit" cx="50.0" cy="214.0" r="13"/></g>
<g><title>kit-actix, 18 nov. : 9 étapes</title><circle class="pt" cx="547.0" cy="196.0" r="5" fill="var(--a)"/><circle class="hit" cx="547.0" cy="196.0" r="13"/></g>
<g><title>kit-actix, 30 nov. : 20 étapes</title><circle class="pt" cx="631.0" cy="130.0" r="5" fill="var(--a)"/><circle class="hit" cx="631.0" cy="130.0" r="13"/></g>
<g><title>kit-actix, 14 déc. : 22 étapes</title><circle class="pt" cx="729.0" cy="118.0" r="5" fill="var(--a)"/><circle class="hit" cx="729.0" cy="118.0" r="13"/></g>
<g><title>kit-actix, 22 déc. : 35 étapes</title><circle class="pt" cx="785.0" cy="40.0" r="5" fill="var(--a)"/><circle class="hit" cx="785.0" cy="40.0" r="13"/></g>
<g><title>kit-fastapi, 8 sept. : 7 étapes</title><circle class="pt" cx="50.0" cy="208.0" r="5" fill="var(--b)"/><circle class="hit" cx="50.0" cy="208.0" r="13"/></g>
<g><title>kit-fastapi, 18 nov. : 8 étapes</title><circle class="pt" cx="547.0" cy="202.0" r="5" fill="var(--b)"/><circle class="hit" cx="547.0" cy="202.0" r="13"/></g>
<g><title>kit-fastapi, 30 nov. : 12 étapes</title><circle class="pt" cx="631.0" cy="178.0" r="5" fill="var(--b)"/><circle class="hit" cx="631.0" cy="178.0" r="13"/></g>
<g><title>kit-fastapi, 14 déc. : 20 étapes</title><circle class="pt" cx="729.0" cy="130.0" r="5" fill="var(--b)"/><circle class="hit" cx="729.0" cy="130.0" r="13"/></g>
<g><title>kit-fastapi, 22 déc. : 30 étapes</title><circle class="pt" cx="785.0" cy="70.0" r="5" fill="var(--b)"/><circle class="hit" cx="785.0" cy="70.0" r="13"/></g>
<g><title>kit-php, 8 sept. : 7 étapes</title><circle class="pt" cx="50.0" cy="208.0" r="5" fill="var(--c)"/><circle class="hit" cx="50.0" cy="208.0" r="13"/></g>
<g><title>kit-php, 18 nov. : 8 étapes</title><circle class="pt" cx="547.0" cy="202.0" r="5" fill="var(--c)"/><circle class="hit" cx="547.0" cy="202.0" r="13"/></g>
<g><title>kit-php, 30 nov. : 11 étapes</title><circle class="pt" cx="631.0" cy="184.0" r="5" fill="var(--c)"/><circle class="hit" cx="631.0" cy="184.0" r="13"/></g>
<g><title>kit-php, 14 déc. : 12 étapes</title><circle class="pt" cx="729.0" cy="178.0" r="5" fill="var(--c)"/><circle class="hit" cx="729.0" cy="178.0" r="13"/></g>
<g><title>kit-php, 22 déc. : 30 étapes</title><circle class="pt" cx="785.0" cy="70.0" r="5" fill="var(--c)"/><circle class="hit" cx="785.0" cy="70.0" r="13"/></g>
<circle cx="806" cy="40.0" r="5" fill="var(--a)"/><text class="n" x="818" y="44.0">kit-actix</text>
<circle cx="806" cy="68.0" r="5" fill="var(--b)"/><text class="n" x="818" y="72.0">kit-fastapi</text>
<circle cx="806" cy="88.0" r="5" fill="var(--c)"/><text class="n" x="818" y="92.0">kit-php</text>
</svg>
</figure>

| Étapes de `harness/ci.sh` | 8 sept. | 18 nov. | 30 nov. | 14 déc. | 22 déc. |
|---|---|---|---|---|---|
| kit-actix | 6 | 9 | 20 | 22 | **35** |
| kit-fastapi | 7 | 8 | 12 | 20 | **30** |
| kit-php | 7 | 8 | 11 | 12 | **30** |

---
## Cinq moments

| Date | Ce qui change |
|---|---|
| **8 septembre** | la famille naît : trois piles, une même architecture hexagonale |
| **18 novembre** | les kits sortent du conteneur : déployés chez un vrai hébergeur |
| **29 et 30 novembre** | kit-actix ouvre la voie : données protégées par personne, Kubernetes |
| **2 au 5 décembre** | kit-fastapi porte la sécurité outillée : le code est attaqué à chaque CI |
| **20 au 22 décembre** | le nivellement : chaque kit reçoit ce que les autres ont prouvé |

---
## Septembre : cloner, et ça marche

- **Un cœur pur** : le domaine et les cas d'usage ne connaissent ni le framework, ni la base.
- **Des adaptateurs au choix** : SQL direct ou ORM, derrière le même port.
- **Un contrat** : le client TypeScript du front est généré depuis OpenAPI.
- **Un seul parcours de référence** : créer, lister, basculer, supprimer.

Le domaine d'exemple est une liste de tâches. Il est fait pour être remplacé.

---
## Novembre : l'hébergeur réel corrige le kit

- Les trois kits tournent à une **adresse publique** le 18 novembre.
- Les gates se connectent désormais **sans privilège**, comme chez l'hébergeur.
- kit-fastapi et kit-php reçoivent les comptes et le **cloisonnement par propriétaire**.
- Le déploiement a trouvé un défaut invisible en local : un refus 413 perdu derrière le frontal.

Depuis, le gate `deploiement` répète la mise en ligne sur une cible jetable.

---
## Fin novembre : kit-actix ouvre la voie

- **Une clé par personne** : effacer quelqu'un, c'est détruire sa clé.
- **L'identité déléguée** à un fournisseur OpenID Connect.
- **Un cluster Kubernetes jetable**, monté comme Sluis, reconstruit depuis ses sauvegardes.

Le 30 novembre, les trois kits reçoivent le gate `plancher` : secrets, inventaire des composants, failles connues. À son premier passage, il fait corriger **12 CVE de Symfony** dans kit-php.

---
## Début décembre : kit-fastapi se fait attaquer

Quatre contrôles deviennent bloquants, parce que du code généré est peu relu :

- **SAST** : lire le code à la recherche de motifs dangereux ;
- **fuzz** : envoyer des requêtes tirées du contrat ;
- **DAST actif** : attaquer l'application en marche ;
- **mutation** : casser le code pour vérifier que les tests le voient.

Une injection SQL posée exprès est vue par les trois premiers.

---
## Mi-décembre : l'avance dépend du kit choisi

| | kit-actix | kit-fastapi | kit-php |
|---|---|---|---|
| Protection par personne | ✓ | | |
| Identité déléguée | ✓ | | |
| Kubernetes | ✓ | | |
| SAST, fuzz, DAST, mutation | | ✓ | |
| Second adaptateur HTTP | | ✓ | ✓ |

Choisir sa pile revenait à **choisir son niveau de sécurité**. C'est ce que le nivellement supprime.

---
## Le nivellement : chaque kit donne et reçoit

- **De kit-actix** vers les autres : protection par personne, OpenID Connect, Kubernetes, maquette cliquable, lint des îlots.
- **De kit-fastapi** vers les autres : les quatre contrôles de sécurité, le contrat durci, la détection des restes du kit.
- **Vers kit-actix** : un second adaptateur HTTP, Axum.
- **Neuf pour les trois** : le second facteur, et une seconde barrière dans la base.

---
## Au 22 décembre, la même grille pour les trois

| Capacité | kit-fastapi | kit-php | kit-actix |
|---|---|---|---|
| SAST, fuzz, DAST, mutation, mutants déclarés | ✓ | ✓ | ✓ |
| Second facteur | ✓ | ✓ | ✓ |
| Seconde barrière en base | ✓ | ✓ | ✓ |
| Protection par personne, courriel chiffré | ✓ | ✓ | ✓ |
| OpenID Connect | ✓ | ✓ API Platform | ✓ |
| Kubernetes comme Sluis | ✓ | ✓ | ✓ |
| Deux adaptateurs HTTP, deux persistances | ✓ | ✓ | ✓ |
| Agents dans le produit | ✓ | en pause | en pause |

Chaque kit a rejoué sa CI entière, verte en un seul passage.

---
## Un vol de mot de passe ne suffit plus

- Le mot de passe juste n'ouvre qu'une **session partielle**, de dix minutes.
- Le **code à six chiffres** ouvre la vraie session. Il ne sert qu'une fois.
- Les échecs verrouillent **de plus en plus longtemps**, mot de passe et code confondus.
- Un jeton d'API ne naît que d'une **session de moins de cinq minutes**.

---
## Un filtre oublié ne montre plus les données d'autrui

Si une requête oublie son filtre, la base refuse elle-même les lignes des autres.

| | PostgreSQL | MariaDB, MySQL |
|---|---|---|
| Kits | kit-fastapi, kit-actix | kit-php |
| Mécanisme | politique de ligne forcée | vue filtrée sur une table privée |
| Qui est là ? | variable posée dans la transaction | table de contexte, par connexion |

La même garantie, avec les moyens de chaque base.

---
## Un gate vert doit vouloir dire quelque chose

Un contrôle qui n'a rien lu ne passe plus pour un contrôle réussi.

- **Échec fermé** : un fichier sauté, une règle illisible ou un journal vide font rougir.
- **Témoins** : chaque règle a son exemple fautif, qu'elle doit signaler.
- **Mutants déclarés** : on retire une protection exprès, et un test doit le voir.

---
## Commun quand c'est possible, propre quand il le faut

| Identique à l'octet près | Propre à chaque kit |
|---|---|
| le verdict du SAST | les règles SAST de son langage |
| le gate `contrat` et ses témoins | l'outil de mutation |
| la détection des restes du kit | la barrière en base |
| les règles de sécurité du front | les identifiants de ses décisions |

Un correctif sur un fichier commun se reporte tel quel dans les trois.

---
## Un projet dérivé sait quoi reprendre

Un projet reçoit une **copie** du kit, puis vit séparément. Le journal `EVOLUTIONS.md` de chaque kit classe ce qui a changé :

| | Ce que le projet en fait | Entrées, trois kits |
|---|---|---|
| correctif de sécurité | il le reporte | 24 |
| changement cassant | il suit la conduite écrite | 40 |
| amélioration | il choisit | 82 |

---
## Mesurer l'écart en une commande

```bash
bash pilote/kit-depuis.sh kit-fastapi <commit d'origine> <projet>
```

1. Le registre du projet garde son **origine** : quel kit, quel commit.
2. Le script liste ce que le projet n'a pas repris, **sans rien modifier**.
3. Le **socle** est remplacé en bloc ; le reste est proposé.
4. Un changement cassant s'arrête pour **arbitrage**.

---
## La suite

- **Rejouer la reprise** sur un projet dérivé réel (#70).
- **Deux comptes de base** chez l'hébergeur, pour que la barrière de kit-php y soit complète.
- **Les agents dans le produit** pour kit-php et kit-actix, à la reprise de l'épopée #63.
