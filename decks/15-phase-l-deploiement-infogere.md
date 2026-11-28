---
titre: Phase L, livrer sur un hébergement que l'on n'administre pas
resume: Sonder avant de promettre, déployer sans compiler ni exposer un secret, puis redéployer seul quand tout est vert, avec un seul arrêt et un retour arrière automatique.
sources: skills/deploiement-heberge-infogere.md, pilote/roles/deployeur-heberge.md, pilote/arbitrage.md
---
# Phase L : livrer

Les parcours `nouveau` et `release` se terminent par une livraison autonome, quand tous les gates bloquants sont verts.

---
## Trois outils qui objectivent

Sur un hébergement infogéré, l'hébergeur tient le système, la base et le frontal, et il en fixe les règles.

| Outil | Ce qu'il dit |
|---|---|
| **La sonde jetable** | ce que l'hébergeur permet vraiment |
| **Le login sans privilège** | ce que l'application suppose sans le dire |
| **La comparaison avec la source** | ce qu'une reprise a conservé |

> Version v0, écrite à partir d'**un seul cas mesuré**. Chaque sonde se rejoue pour chaque hébergeur.

---
## Sonder avant de promettre

- Une affirmation ne vaut que vérifiée **deux fois** : par la documentation **et** par un essai réel, jetable.
- **La sonde précède la décision.** Cas mesuré : on pensait devoir changer de framework, la sonde a montré que l'hébergeur lançait n'importe quel binaire. 453 routes n'ont pas été réécrites.
- **La preuve minimale précède l'application** : un binaire minimal, joint depuis Internet, qui reste en place comme premier retour arrière.
- **On ne mesure jamais la charge chez l'hébergeur** : on la mesure dans des conteneurs bridés aux limites de l'offre.

---
## Le login sans privilège révèle les défauts latents

Se connecter en superutilisateur **cache** ce que l'application doit à ce privilège.

Cas mesuré : l'isolation des tenants par RLS ne tenait que parce que tout se connectait en superutilisateur. Avec un login sans privilège, **11 tests d'adaptateurs sur 90** et **8 tests de contrat sur 14** échouaient.

- **Règle** : avant de croire à une isolation, rejouer les tests d'intégration avec le login de la cible.
- Ce rejeu devient un **gate**.
- Une **garde au démarrage** refuse un login superutilisateur : sans elle, l'isolation disparaît **sans aucun symptôme**.

---
## Déployer sans compiler ni exposer un secret

- **Le serveur ne compile rien** : on construit sur le poste, dans une image de la même distribution.
- **Les secrets naissent sur le serveur** : jamais en argument, jamais dans une sortie d'outil ; le jeton reste dans un fichier ignoré par git.
- **La bascule est atomique** : envoi sous un autre nom, puis renommage ; la version précédente est gardée.
- **Les migrations se jouent une fois**, sur décision du déploiement, jamais à chaque démarrage.
- Aucun programme ne choisit lui-même un port dans la plage que l'hébergeur attribue.

---
## Répéter en local, puis jouer une fois

- Une **cible jetable** qui ressemble à l'hébergeur reçoit le **vrai script**, deux fois : le second passage prouve qu'aucune migration n'est rejouée. C'est le gate `deploiement`.
- **Contre l'hébergeur, le smoke est allégé et joué une seule fois.** Cas mesuré : neuf parcours complets enchaînés ont fait bloquer l'adresse du poste par le frontal, **pour tous les sites du compte, production comprise**.
- Une adresse neuve attend **environ trois minutes** son certificat : on attend, on ne contourne pas la vérification.
- Le déploiement réel trouve aussi ce que la répétition ne montre pas (cas mesuré : un refus 413 perdu une fois sur huit).

---
## Reprendre une instance sans que l'utilisateur le voie

- **Comparer avec la source** : nombre de lignes par table, réponses publiques identiques octet pour octet, refus sans jeton, journaux sans erreur.
- **Chaque différence s'explique ou bloque.**
- Une preuve échappe à la machine : **une connexion réelle, faite par l'humain**. Elle seule prouve que la clé de chiffrement a suivi.
- Tant qu'elle n'est pas faite, le registre porte **« connexion non prouvée »**.

---
## Deux séquences, un aiguillage

| « Version en service » au registre | Séquence |
|---|---|
| vide | **A** : premier déploiement ou reprise |
| remplie, avec son commit | **B** : redéploiement |

- La **cible** se lit au bloc « Cible de déploiement » du registre ; elle n'est demandée **qu'une fois**.
- **Ni jeton, ni mot de passe, ni nom de compte dans un registre** : ce qui identifie le compte vit dans un fichier local ignoré par git.

---
## Séquence A : premier déploiement

1. **Sonder**, et dater chaque réponse au registre.
2. **Poser la preuve minimale**.
3. **Rejouer les tests** avec un login sans privilège.
4. **Un ADR par écart** qui change une décision : arrêt, l'humain arbitre la modalité.
5. **Déployer** (et, en cas de reprise, restaurer avant toute migration).
6. Smoke public vert en **un passage**.
7. La bascule de domaine est **préparée et testée** ; **l'humain bascule le DNS**.

---
## Séquence B : redéployer sans question

1. Tous les gates bloquants **verts sur le head**, arbre de travail **propre**.
2. **Une migration de schéma ?** On compare le dossier des migrations entre la version en service et le head, sans réseau. Une différence, ou un commit introuvable : **arrêt**, arbitrage 🔴.
3. Lire la cible au registre.
4. **Livrer** par le script du projet.
5. **Prouver** par le smoke public, un seul passage.
6. Vert : inscrire la version en service et garder la précédente.
7. Rouge : **retour arrière sans demander**, puis un smoke sur la version restaurée.

---
## Les arrêts d'un redéploiement

- **La migration de schéma** est le seul point irréversible d'un redéploiement : le retour automatique remet le **code**, pas le schéma.
- **Instance dégradée après le retour arrière** (smoke encore rouge, ou script de retour en erreur) : arrêt, et l'humain décide. **Pas de troisième passage.**
- Sans jeton, la livraison **n'est pas faite** quand la pile demande un redémarrage : le rôle le dit et s'arrête.

> **Non prouvé à ce jour** : la création par l'API et le script de retour des kits ne sont prouvés que par la répétition locale.

---
## Ce qui s'ouvre ensuite

La **première livraison réussie** ouvre la porte **`exploitation`** : sonde de santé, correctifs, et redéploiement par la séquence B.

Points irréversibles de la séquence A, arbitrés par l'humain : garder ou changer de framework, changer le mode d'isolation, reprendre la clé de chiffrement, restaurer, **basculer le domaine**, passer à des **données réelles**.
