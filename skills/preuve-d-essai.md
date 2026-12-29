# Skill — Preuve d'essai

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué à ce que l'on **affirme** d'une infrastructure ou d'une procédure. L'outil qui objective est la **sortie gardée** d'une commande versionnée, relue par quelqu'un qui ne l'a pas jouée. Tenu par le persona [relecteur de preuves](../personas/relecteur-de-preuves.md) ; la procédure écrite, elle, est éprouvée par le [lecteur neuf](../personas/lecteur-neuf.md). Compagnon de `cycle-dev.md` (les tests du code) et de `convergence-iac.md` (l'état d'un serveur).*

---

## Le cercle pour un essai

- **Conception** — tu écris la phrase que tu veux pouvoir dire, et ce qui la rendrait fausse.
- **Construction** — un exercice versionné : une commande, un code de retour.
- **Résultat** — il est joué **rouge d'abord** : la panne, l'attaque ou l'oubli réussit sans la mesure.
- **Évaluation** — la même commande devient verte avec la mesure ; la sortie est gardée et relue.
- **Amélioration** — le défaut trouvé devient un contrôle permanent ; la leçon va au registre.

## Cinq états, jamais confondus

| État | Ce qu'il faut pour le dire |
|---|---|
| Planifié | une décision ou une exigence écrite |
| Écrit | un script existe |
| Prouvé | il a été joué, il est vert, sa sortie est gardée |
| Rejoué | il est vert au moins deux fois, séparément |
| Documenté | un texte permet de le refaire à la main |

**Un essai sans sortie gardée n'a pas eu lieu.** Un plan qui dit « répété » sans citer la sortie doit dire « à jouer ». L'état se calcule depuis le registre des essais ; il ne se saisit pas à la main.

## Les règles

1. **Un témoin de chaque côté.** Un refus ne prouve rien si l'acceptation n'a pas été vue juste avant, par le même chemin.
2. **Attaquer le contrôle lui-même.** « Le service a fini » ne veut pas dire « le travail est fait » : compter ce qui reste à faire.
3. **Garder le contre-essai.** La mesure retirée, le rouge revient. Sinon, le vert tient à autre chose.
4. **Nommer la portée.** Un essai sur un stockage simulé ne prouve pas le vrai ; une machine seule ne prouve pas un cluster. Le dire à côté du résultat.
5. **Pas de cause sans vérification.** Écrire « cause non établie » plutôt qu'une cause probable donnée pour sûre.
6. **Une perturbation annule la mesure.** Réseau coupé, machine partagée, horloge qui saute : on rejoue, vert compris.
7. **Mesurer d'ailleurs.** Un port, un délai ou une copie se vérifient depuis une autre machine que celle qui est jugée.
8. **Aller jusqu'au second tour.** Restaurer, puis sauvegarder de nouveau, puis restaurer encore : beaucoup de défauts sont dans le retour.

## Confier un essai à un agent

Le brief dit : la machine et la copie de travail qui lui appartiennent ; ce qu'il ne touche pas ; la preuve attendue ; quand s'arrêter et demander. Et toujours :

- **savoir où l'on est** : toute commande qui change quelque chose commence par un garde qui n'existe que sur la machine visée. Ailleurs, la suite ne part pas ;
- **une seule main par fichier et par machine** ; un défaut trouvé chez un autre se signale, il ne se corrige pas sur place ;
- **toute attente a une limite** et un marqueur de fin ;
- **le rapport sépare** ce qui est joué, lu dans le code, déduit, et supposé ;
- **celui qui a construit ne valide pas**. Son rapport est une affirmation : on ouvre la sortie avant de la répéter.

## Points sensibles — la grille de veto

- **Altérité** — données fictives seulement, tant que la preuve n'est pas faite. Ce qui est déposé sous verrou ne s'efface plus : y mettre le strict nécessaire.
- **Réversibilité** — on n'essaie pas sur un système en service. L'y porter est une décision humaine, avec le retour arrière déjà joué.
- **Transparence** — les limites s'écrivent avec le résultat. « Visé » n'est pas « conforme ».

## Coût

Surtout du temps de machine. Une machine louée à l'heure et rendue le jour même coûte moins que la panne découverte en service. Le coût caché est la relecture : elle ne se saute pas.

---

*Registre guidance / trace. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
