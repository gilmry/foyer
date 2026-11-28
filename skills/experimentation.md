# Skill — Expérimentation (test A/B)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, compagnon de `adoption.md`. L'outil qui **objective** est un **groupe témoin tiré au hasard** : on ne compare pas « avant » et « après », on compare deux groupes exposés en même temps, qui ne diffèrent que par le changement testé. Tenu par le persona growth engineer (mode commerce) ou support engineer (mode communauté).*

---

## Le cercle pour une expérience

- **Conception** — tu écris l'**hypothèse falsifiable avant** de construire quoi que ce soit, dans une fiche d'expérience (ci-dessous) : le changement, **une** métrique principale, les métriques garde-fous, l'effet minimal qui vaut la peine (MDE), la taille d'échantillon et la durée **calculées**, la règle de décision. Une hypothèse écrite après le résultat n'est pas une hypothèse.
- **Construction** — tu poses le changement derrière un **interrupteur de fonctionnalité** (feature flag), avec une **affectation aléatoire stable** par utilisateur (hachage de son identifiant, pas un tirage à chaque visite) et un **journal d'exposition** (qui a vu quelle variante, quand).
- **Résultat** — le trafic réel passe, pendant la durée prévue.
- **Évaluation** — à la date prévue **seulement** : contrôle du ratio d'échantillon (un 50/50 qui sort en 54/46 trahit un défaut d'affectation, le résultat est invalide), garde-fous, puis le test statistique sur la métrique principale.
- **Amélioration** — déployer la variante, la retirer, ou reformuler l'hypothèse. Le résultat devient la **Confidence** de RICE dans `adoption.md` : c'est la preuve la plus forte qu'on puisse lui donner.

## La règle de lucidité : le petit trafic

Un indépendant a rarement assez de trafic pour un test A/B. C'est le premier calcul à faire, avant tout le reste.

Ordre de grandeur (α = 5 %, puissance = 80 %, règle de Lehr) : **n par groupe ≈ 16 × p(1 − p) ÷ MDE²**, avec p le taux de base et MDE l'écart absolu à détecter. Exemple : passer d'une conversion de 3 % à 4 % demande environ **4 700 visiteurs par groupe**, soit près de 9 400 en tout.

Si cette taille n'est pas atteignable dans une durée raisonnable (quatre semaines par défaut, pour couvrir les cycles hebdomadaires sans laisser le contexte changer) :

1. **Tester un changement plus gros** : un MDE plus large divise vite l'échantillon requis.
2. **Changer d'outil d'objectivation** : cinq entretiens ou tests d'usage filmés trouvent la plupart des blocages d'un parcours, sans statistique ; un avant/après daté, avec ses biais nommés dans la fiche.
3. **Ne pas faire le test.** Un A/B sous-dimensionné produit un faux sentiment de preuve : c'est le mode d'échec « assez fiable pour qu'on cesse de vérifier ».

Un test non concluant ne prouve pas l'absence d'effet : il dit que l'effet, s'il existe, est plus petit que le MDE.

## Les erreurs qui invalident un test

- **Regarder avant la fin** et s'arrêter dès que « ça passe » : le taux de faux positifs explose. La durée est fixée à la conception ; un arrêt anticipé n'est permis que pour un garde-fou franchi.
- **Changer de métrique en cours** de route, ou en choisir une après coup parmi dix.
- **Tester plusieurs changements à la fois** dans une même variante : on ne sait plus ce qui a joué.
- **Ignorer la nouveauté** : une variante gagne parfois parce qu'elle est nouvelle ; d'où la durée minimale de deux cycles hebdomadaires.

## Conditionnement par archétype

- **full-stack** — l'expérience porte sur un parcours UI ; la variante gagnante met à jour le parcours de référence, donc la vidéo et la doc de `documentation-vivante.md`.
- **API-first** — on n'expérimente pas sur un contrat : changer une réponse pour une partie des consommateurs casse leurs intégrations. Un changement de contrat passe par le versionnement (`contrat-api.md`).
- **stateful** — une variante qui **migre des données** n'est pas une expérience : elle n'est pas réversible par un interrupteur. Elle passe par la voie normale (story, migration réversible, gate).

## Points sensibles — la grille de veto

- **Altérité** — on expérimente sur des personnes. Aucune variante ne dégrade délibérément le service, la sécurité ou l'accessibilité, et aucune ne repose sur un procédé trompeur (dark pattern). La mesure respecte le consentement (RGPD et directive ePrivacy) ; sans consentement, elle reste agrégée, sans identifiant persistant, et le DPO valide ce choix. **Tester des prix différents** auprès de clients au même moment touche l'équité et le droit de la consommation : **l'humain valide**, après avis juridique.
- **Réversibilité** — chaque variante se coupe instantanément par l'interrupteur, sans redéploiement. L'interrupteur est retiré du code quand la décision est prise : un flag oublié est de la dette.

## La fiche d'expérience

Une fiche par expérience, versionnée dans le dépôt du projet (`docs/experiences/AAAA-MM-JJ-<sujet>.md`), écrite **avant** le lancement et complétée à la fin :

```
Hypothèse     : si <changement>, alors <métrique> passe de <x> à <y>, parce que <raison>.
Étape RACE    : Reach | Act | Convert/Adopt | Engage
Métrique      : <une seule>          Garde-fous : <erreurs, temps de réponse, désabonnements…>
Taux de base  : <p>   MDE : <écart absolu>   n par groupe : <calculé>   Durée : <dates>
Règle         : on déploie si <condition>, on retire si <condition>, sinon <décision par défaut>.
Validation    : <humain, si prix ou point sensible>
--- après ---
Ratio observé : <A/B>   Résultat : <effet, intervalle de confiance>   Décision : <…>
```

## Coût

Fort wall-clock (le trafic s'accumule dans le temps), peu de tokens. Le coût caché est le **trafic** lui-même : une expérience en cours occupe l'audience, deux expériences sur le même parcours se brouillent l'une l'autre. On en mène une seule à la fois par parcours.

---

*Registre guidance / trace : une expérience n'est jamais un gate. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
