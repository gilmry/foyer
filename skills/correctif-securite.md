# Skill — Correctif de sécurité en production (changement d'urgence)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué au **cycle de vie** du logiciel après la livraison. L'outil qui objective est double : le **plan de gestion des vulnérabilités** du projet (`../bmad/livrables/plan-vulnerabilites.template.md`) tranche l'urgence, la **suite de gates et le smoke public** prouvent que le correctif ne casse rien. Tenu par le persona [mainteneur sécurité](../personas/mainteneur-securite.md). En ITIL, c'est un **changement d'urgence**.*

---

## Le trou qu'il ferme

Les trois premières portes du pilote s'arrêtent à la livraison. Mais un produit en production reçoit des failles qu'il n'avait pas à sa sortie : un avis de sécurité, une PR du bot de montée de version, un signalement de divulgation coordonnée. Sans porteur, ces signaux attendent la prochaine release, et le délai du plan est dépassé sans que personne l'ait décidé.

## Le cercle pour un correctif

- **Conception** — trier le signal et fixer son **délai** (ci-dessous).
- **Construction** — une **branche de correctif tirée du tag en production**, pas de la branche de développement : on ne livre que la correction, pas le travail en cours.
- **Résultat** — la montée de version, ou la mitigation.
- **Évaluation** — le plancher des gates, la suite complète, un test `@security` qui reproduit la faille quand c'est possible, puis le smoke public après livraison.
- **Amélioration** — le correctif est reporté dans la branche de développement ; la faille devient un test du backlog commun (`cycle-dev.md`) et ne peut plus revenir.

## Trier : la sévérité retenue, puis le délai

Le tri suit les trois questions du plan du projet (§3 : atteignable, exposé, exploité). Les indicateurs de l'industrie les **nourrissent**, ils ne les remplacent pas :

| Indicateur | Ce qu'il dit | Ce qu'il nourrit |
|---|---|---|
| **CVSS** | la gravité théorique, de 0 à 10 | la sévérité de départ |
| **EPSS** | la probabilité d'exploitation dans les 30 jours | la question « exploité ? », en probabilité |
| **Catalogue KEV de la CISA** | la faille est **déjà exploitée** | relève d'un cran : « critique, ou exploitée activement » |
| **Atteignabilité** | le code vulnérable est-il appelé dans *ce* produit ? | abaisse une faille de dépendance jamais appelée |

**La grille de veto passe par-dessus** : une faille qui expose les données ou les droits de tiers monte d'un cran, quel que soit son score (**altérité**).

Les **délais sont ceux du plan du projet** (défaut : 7 jours pour critique ou exploitée, 30 pour haute, 90 pour moyenne, backlog pour basse). On ne les invente pas au cas par cas ; les abaisser se trace en ADR.

## Deux voies de livraison

1. **Correctif ou version mineure.** Branche de correctif → montée de version → plancher des gates et suite complète → livraison par la **séquence B** du déployeur (`../pilote/roles/deployeur-heberge.md`, ou la convergence IaC sur un serveur administré) : un seul smoke public, retour arrière automatique s'il est rouge, **sauf en départ automatique** où la page de maintenance remplace le retour arrière (plus bas).
2. **Version majeure nécessaire pour combler la faille.** Même chemin, avec une vérification renforcée, car une montée majeure peut changer le comportement sans casser un test :
   - le parcours de référence rejoué **avec sa régression visuelle** (goldens, `documentation-vivante.md`) ;
   - un passage du [testeur exploratoire](../personas/testeur-exploratoire.md) sur les écrans touchés ;
   - la lecture des ruptures annoncées par la dépendance.
   La mise en production d'un correctif majeur est un **point d'arbitrage** : tu présentes la preuve, **l'humain valide**, ou, pour un correctif obligatoire, laisse passer le délai de veto (section suivante).

Une migration de schéma reste un arrêt, même en urgence : c'est le seul point irréversible d'un redéploiement.

## Départ automatique à défaut de validation (ADR-051 de Sluis)

Pour un correctif **obligatoire** (critique ou haute après le tri, version corrigée publiée), l'attente de l'humain ne bloque plus : **la sécurité passe avant l'expérience client et le business**.

- **Délai de veto** après la notification : **5 h** pour une critique ou une faille exploitée activement, **18 h** pour une haute. Sans veto, le silence vaut accord et le correctif part.
- **Garde-fous, tous verts** : pyramide complète, mutants verts sur le diff (`ADR-mutants-declares.md`), diff borné aux dépendances de l'avis et au code nécessaire pour compiler, version corrigée publiée depuis 24 h (sauf exploitation active), provenance vérifiée, **aucune migration de schéma**. La régression visuelle et le passage exploratoire tournent sans bloquer : un produit défiguré est accepté.
- **Smoke rouge après le départ** : pas de retour arrière vers la version vulnérable. Le produit passe en **page de maintenance** : « Une mise à jour de sécurité, rapportée par nos outils de sécurité, est en cours. Par mesure conservatoire, le service a été placé en mode maintenance. » La sortie de maintenance est humaine.
- **Revue a posteriori** au plus tard le jour ouvré suivant, tracée dans le registre des changements d'urgence.
- **Budget API dédié** pour l'adaptation, le tri ambigu et la revue : clé séparée de tout abonnement, 50 $ par mois. Budget épuisé : les montées sans adaptation partent quand même, l'adaptation retombe sur l'humain.

Un projet sans mutants déclarés reste sur la voie humaine.

## Pas encore de correctif

Si aucune version corrigée n'existe : **mitiger** (désactiver la fonctionnalité touchée, restreindre l'exposition, configuration), et tracer le risque accepté dans un **ADR daté** avec sa date de réexamen. Accepter n'est pas ignorer.

## Notifier

Une vulnérabilité **activement exploitée** ou un incident grave peut déclencher une obligation de notification (CRA, NIS2) dans des délais courts. Tu prépares le dossier (faits, produits et versions touchés, mesures prises) ; **la décision de notifier, et à qui, reste humaine**, et les délais exacts se vérifient pour le cas en cause. C'est l'angle mort n°2 de `conformite.md` §5 : il a désormais un porteur, pas encore un mécanisme.

## Ancrage conformité

CyFun 2025 : plan de gestion des vulnérabilités (ID.RA-08.1 ★I), son automatisation à Essential (ID.RA-08.2 E), correctifs installés selon le risque (PR.PS-02.1 I). Le délai tenu, ou l'ADR qui l'a déplacé, en fait preuve.

## Coût

Peu de tokens, wall-clock court mais **contraint** : le délai du plan est une échéance, pas une estimation. Le coût caché est la branche de correctif oubliée : un correctif non reporté dans la branche de développement revient à la release suivante.

---

*Registre guidance / trace ; le plancher des gates et la séquence B restent le filet. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
