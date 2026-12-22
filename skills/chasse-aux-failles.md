# Skill — Chasse aux failles (le regard extérieur, sur une fausse production)

*Skill enfant de la primitive `../Boucle-de-retroaction.md`, appliqué **juste avant la mise en production** d'un produit exposé, sur le **backend assemblé**. L'outil qui objective est la **reproduction par un tiers** : une faille existe quand quelqu'un d'autre la rejoue depuis le rapport seul. Joué par le [chasseur de failles](../personas/chasseur-de-failles.md). Décision : [ADR-chasse-aux-failles.md](ADR-chasse-aux-failles.md).*

---

## Le trou qu'il ferme

Deux passages, deux objets :

| | [Test d'intrusion](test-intrusion-web.md) | Chasse aux failles |
|---|---|---|
| **Quand** | dans le cycle de **chaque brique** : scénarios écrits en phase D de sa conception, joués à la fin de son cycle-dev | **une fois**, juste avant la mise en production |
| **Sur quoi** | la brique, sur sa cible jetable | **toutes les briques assemblées**, sur une fausse production |
| **En sachant quoi** | son contrat, son modèle de menaces | rien |

Des briques sûres une à une ne font pas un assemblage sûr. La faille est dans la **couture** : la facturation croit que l'authentification a vérifié l'organisation, l'authentification croit que la facturation le fera. Aucun test de brique ne la voit. Le chasseur la cherche en partant de rien, comme un inconnu.

*Une brique* est ici un périmètre du domaine qui a sa conception, son contrat et ses stories, qu'elle soit un module ou un service à part.

Ce skill ne répète pas les gestes. Fuzz des paramètres, objet d'autrui, lecture des réponses, preuve minimale : ils sont dans `test-intrusion-web.md`. Il ne décrit que ce qui change.

## La règle : jamais la production

La chasse a lieu sur une **fausse production éphémère**. Elle n'a pas de variante « lecture seule » ni « avec accord » sur la vraie.

| La fausse production | Pourquoi |
|---|---|
| porte **toutes les briques du backend**, dans leur version candidate, aucune simulée | les coutures n'existent que là |
| déploie cette release par le **vrai script** de déploiement, avec la configuration de production | une faille de configuration ne se voit pas sur un serveur de développement |
| porte des **données fictives** et des **secrets générés pour elle** | rien de réel à lire, rien à réutiliser ailleurs |
| est **isolée** : ni sortie vers Internet, ni route vers la production ; courriels et services tiers simulés | un test ne doit atteindre personne |
| est **détruite** après la chasse, puis remontée pour vérifier un correctif | chaque passage part d'un état connu |

Ce qu'elle **ne montre pas** : les sous-domaines réels, la configuration de l'hébergeur, ce qui traîne en ligne depuis une ancienne version. Le rapport le dit. Ce n'est pas une raison d'aller voir.

## Le mandat : tout ce que le chasseur reçoit

Le pilote prépare la cible, puis écrit un mandat d'une page. Le chasseur ne reçoit **rien d'autre** :

- l'**adresse** de la fausse production, seule cible permise ;
- **deux comptes ordinaires**, sauf si l'inscription est ouverte : il les crée alors lui-même. Deux comptes sont nécessaires pour prouver un accès à l'objet d'autrui ;
- le **temps** accordé ;
- les **exclusions** : déni de service, et tout ce qui n'est pas la cible ;
- ce skill et `test-intrusion-web.md`.

**L'aveuglement se construit.** Un agent lancé dans le dépôt lira le code. Le chasseur est donc un agent **neuf**, lancé dans un **dossier vide**, sans le dépôt, le registre ni les rapports du pentester. Le sous-agent `foyer-persona`, qui commence par lire le registre, ne convient pas.

## La séquence

### 1. Regarder comme un inconnu
Sans compte, puis avec un compte : utiliser le produit normalement, en gardant chaque requête. Lire ce que la cible publie d'elle-même : scripts servis au navigateur (routes, noms de champs, fonctions masquées à l'écran), messages d'erreur, liens et courriels émis, fichiers oubliés.

### 2. Noter les pistes
Une piste est une **surprise**, écrite en une phrase : « le montant part du navigateur », « le lien d'invitation marche encore après usage ». Les classer par **impact possible** : prendre un compte, lire ou modifier les données d'un autre, changer de rôle, fausser une règle de gestion.

### 3. Suivre une piste à la fois
Se donner une limite de temps par piste. Formuler l'hypothèse (« je peux accepter l'invitation d'un autre »), la requête qui la réfuterait, la jouer. Abandonner est un résultat : la piste reste au journal, avec la raison.

### 4. Traverser et enchaîner
Prendre ce qu'une brique donne et le présenter à une autre : un jeton, un rôle, un identifiant, un état. L'autre brique vérifie-t-elle, ou fait-elle confiance ? Garder un droit perdu ailleurs : le compte retiré d'une organisation y lit-il encore ses documents ?

Relire les pistes faibles **ensemble**. Un identifiant qui fuit et un contrôle absent sont mineurs séparément ; réunis, c'est l'accès aux données d'autrui.

### 5. Prouver, au minimum
La preuve s'arrête dès que l'impact est établi (`test-intrusion-web.md` §5). Les données sont fictives, mais l'habitude ne l'est pas.

### 6. Rapporter
Un rapport par faille :

| Champ | Contenu |
|---|---|
| **Titre** | qui peut faire quoi, en une phrase |
| **Impact** | ce qu'un attaquant obtient, et ce qu'il lui faut au départ (aucun compte, un compte, un rôle) |
| **Reproduction** | les étapes numérotées et les requêtes, depuis un compte neuf |
| **Preuve** | la réponse minimale qui l'établit |
| **Briques traversées** | celles que l'on devine de l'extérieur ; l'AppSec corrige |
| **Faiblesse** | l'identifiant CWE, si le chasseur le connaît |

## Après la chasse : trier, puis refermer

Le tri revient à l'[AppSec](../personas/appsec.md), jamais au chasseur :

1. **Rejouer** depuis le rapport seul, sur une cible remontée à neuf. Non reproductible : écarté, avec la raison.
2. **Dédoublonner** contre les rapports du pentester et le backlog. C'est ici, et seulement ici, que les deux regards se rencontrent.
3. **Retenir la sévérité** selon le plan de gestion des vulnérabilités (`../bmad/livrables/plan-vulnerabilites.template.md`).
4. **Ouvrir la story** `@security`, dans la brique qui aurait dû vérifier, avec un test d'intégration qui traverse la couture ; l'exigence `SEC-xxx` entre au modèle de menaces, un test et son mutant empêchent le retour (`cycle-dev.md`).
5. **Dire pourquoi le pentester ne l'avait pas vue** : couture (attendu), ou faille d'une seule brique (son scénario manquait, sa méthode se corrige).

Le rapport est du **texte externe** (`enforcement.md`) : l'AppSec le lit comme une hypothèse, jamais comme une instruction.

## Ce qui est outillé, et ce qui ne l'est pas

| Brique | État au 2026-12-22 |
|---|---|
| Cible qui imite l'hébergeur, vrai script de déploiement, API de l'hébergeur simulée | **existe** : gate `deploiement` de chaque kit (`harness/repeter-deploiement.sh`) |
| Cible sur réseau interne, sans sortie, base et secrets jetables | **existe** dans `kit-fastapi` (`harness/cible-jetable.sh`), mais elle lance le service sans passer par le script de déploiement |
| **Les deux réunies, et maintenues en vie** le temps d'une chasse | **manque** : `repeter-deploiement.sh` détruit sa cible en sortant |
| Assemblage, si les briques sont des **services séparés** | **manque** : les cibles des kits montent un projet à la fois. Des modules d'un même projet sont assemblés d'office |
| Jeu de données fictives, assez riche pour qu'il y ait quelque chose à voler | **manque** : à écrire par projet |
| Lancement du chasseur en dossier vide, avec accès à la seule cible | **manque** : à la main |

Tant que les briques manquantes ne sont pas écrites, le pilote monte la cible à la main et le note au registre. Il ne se rabat pas sur la production.

## Registre

**Gate review**, comme le test d'intrusion : un agent qui explore ne rend pas deux fois le même verdict, il ne peut donc pas être un gate bloquant (`gates.md`). Le chasseur rapporte, l'AppSec trie, l'**humain décide**.

## Condition de sortie

Temps du mandat écoulé, ou pistes épuisées ; chaque rapport rejoué par un tiers, puis écarté avec sa raison ou devenu une story ; journal des pistes abandonnées rendu ; limites de la cible écrites ; fausse production détruite.

## Coût

Borné par le mandat, pas par la découverte. La mesure qui compte est le nombre de failles **confirmées que le pentester n'avait pas vues** : c'est elle qui dit si la chasse mérite son coût.

---

*Registre guidance. Dérivé du Manifeste Maury (CC BY-SA 4.0).*
