---
titre: La documentation vivante, la preuve de valeur
resume: Un parcours écrit une fois, rejoué trois fois : correctness, valeur lisible, apparence ; sans dette de documentation possible.
sources: skills/documentation-vivante.md, skills/contrat-api.md
---
# La documentation vivante

La preuve de valeur, et pourquoi elle ne peut pas s'éroder.

---
## Le piège

Un projet full-stack peut **passer tous ses gates** et rester inutilisable pour un humain : les parcours ne sont que des lignes vertes dans une CI, et personne ne voit *à quoi ça ressemble*.

Une documentation **écrite à part** s'effondre dès qu'on cesse de la mettre à jour.

Le défaut n'est pas l'absence de test E2E : c'est l'absence d'un **rendu du parcours, en valeur, qui ne peut pas s'éroder**.

---
## Un parcours, deux lectures

Le **parcours de référence** est écrit une seule fois ; deux harnais distincts le rejouent.

| | **E2E** | **Preuve de valeur** |
|---|---|---|
| Rejoue | à la vitesse | **en cadence : 1 action, 1 seconde** |
| Rend | vert ou rouge | galerie HTML, captures, vidéo |
| Bloque le build | **oui** | **non** (rapport) |
| Répond à | « ça marche ? » | « à quoi ça ressemble ? » |

Un parcours peut être correct et incompréhensible, et inversement.

---
## La troisième lecture : l'apparence

À la **bascule de rendu D2** (îlots-first), il faut prouver que l'écran migré **ressemble** à celui qu'il remplace.

La **régression visuelle** rejoue le même parcours, avant et après, et compare à des **goldens** avec une tolérance définie. Elle **bloque** la bascule.

1. Les goldens sont **capturés sur l'ancien rendu**, jamais recalés sur le nouveau (sinon le nouveau prouve qu'il est égal à lui-même).
2. Le harnais **doit importer** le parcours partagé : une référence dessinée ne prouve rien.

---
## Quatre éléments, non optionnels

1. **Une source de vérité partagée** : le parcours (étapes, description métier, action, assertion), consommé par tous les harnais.
2. **Le rythme** : une action, une pause d'environ une seconde, une capture. Un pas lisible par l'œil, pas un film ralenti ; une constante nommée.
3. **Un harnais séparé**, publié en CI comme **artefact**, jamais bloquant.
4. **Un invariant anti-dette** : un harnais qui ne rejoue plus le parcours fait passer la suite au **rouge**.

---
## Pourquoi il n'y a pas de dette de documentation

- **La doc est dérivée, pas écrite** : produite en rejouant le parcours, sans page à synchroniser.
- **Le parcours s'écrit au fil de l'eau** : une étape (et son assertion) s'ajoute au moment où l'écran existe, au bleu du cycle dev.

Pas de phase « maintenant il faut écrire la doc », donc rien qui s'accumule en fin de sprint.

---
## Les pièges, et leur antidote

| Tentation | Antidote |
|---|---|
| « L'E2E vert, c'est déjà la preuve » | il prouve que ça marche, pas que c'est lisible |
| « On écrit la doc à la fin du sprint » | c'est exactement la dette |
| « On met la capture dans le test E2E » | le gate devient lent, le rapport devient un verdict |
| « Une seconde, c'est arbitraire » | c'est le pas lisible ; il reste réglable |
| « On commite la galerie comme du code » | artefact dérivé : on rejoue, on n'édite jamais |

---
## Selon l'archétype

- **Full-stack** : les quatre éléments, plus la régression visuelle dès qu'une bascule D2 est engagée.
- **API-first** : pas d'écran à filmer ; la valeur lisible, c'est le **contrat matérialisé** et ses tests.
- **Stateless** : la doc des fonctions et des contrats ; pas de cadence.
- **Petit projet** : un seul parcours suffit souvent ; la cadence et le harnais séparé restent.

---
## Ce qui reste humain

La preuve de valeur n'est pas un point irréversible, mais deux jugements appartiennent à l'humain :

1. **Quels parcours sont « critiques »** : choisir ce qu'on filme, c'est dire ce qui vaut d'être vu.
2. **Le verdict de valeur** : regarder la galerie et dire « c'est bien » ou « ça ne va pas ».

> L'agent produit la preuve ; l'humain en tire le jugement.
