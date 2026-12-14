# Triage des mutants survivants — kit-fastapi

Le gate est au plancher depuis le 2026-12-02 (décision du PO) : il rougit quand le score passe sous
`seuil.txt` (83 %). Le seuil est un garde-fou, pas un objectif : un score se gonfle par des tests qui
n'affirment rien d'utile, c'est au gardien de tags de le voir. Chaque survivant est tué par un test, ou accepté ici avec
sa raison. Un survivant nouveau, absent de ces familles, est à trier
(`harness/rapports/mutation/survivants.diff` donne la modification de chacun).

## Mesure (2026-12-02, mutmut 3.8.0, `app/domain` et `app/application`, tests sans base)

| Passage | Mutants | Tués | Survivants | Sans test | Score |
|---|---|---|---|---|---|
| Premier | 374 | 272 | 93 | 9 | 74,5 % |
| Après quinze tests ajoutés | 374 | 306 | 59 | 9 | 83,8 % |

Deux passages de suite donnent les mêmes survivants. Durée : 35 s à 2 min 30 selon la charge.

## Ce que le premier passage a montré (tests ajoutés)

- La validation du cas d'usage « créer » pouvait disparaître : un libellé trop long ou non stockable
  passait, seul le libellé vide restait refusé par l'entité.
- L'empreinte pouvait ignorer la valeur (toutes les empreintes égales) sans qu'un test rougisse.
- Le sujet de la limite d'essais pouvait être le même pour tous les courriels (un compte verrouillé
  les verrouillait tous).
- Bornes : jeton expiré à l'instant exact de l'échéance, longueur maximale du courriel et du mot de
  passe, à l'inscription et à la connexion.
- Dates et contenu : date de modification à la bascule, date de création du compte et du jeton,
  type et échéance du jeton remis, purge des jetons expirés, erreurs gardées par les exceptions.

## Survivants acceptés (59)

| Famille | Nombre | Raison |
|---|---|---|
| Texte d'un message d'erreur (casse, `XX…XX`, `None`) | 47 | les tests vérifient le type de l'erreur et qu'un message existe, pas sa formulation ; la formulation n'est tenue par aucun test : choix assumé, un message peut être reformulé sans rien casser |
| `encode("utf-8")` devenu `encode("UTF-8")` | 3 | équivalent |
| `TodoNotFoundError.with_id(None)` | 3 | équivalent : l'argument n'entre pas dans le message, à dessein |
| Préfixe du sujet de la limite d'essais (`"essai:"`) | 2 | équivalent tant que le préfixe est le même partout ; il ne sépare que des usages de la même clé |
| `valid = None` ou `True` pour un compte inconnu | 2 | équivalent : la ligne suivante refuse aussi sur `account is None` (double garde voulue) |
| `is_storable(id) or True` dans lire et basculer | 2 | équivalent sur le double en mémoire ; la garde évite une requête à la base, vue par le smoke HTTP (identifiant avec octet NUL, 404 et non 500) |

## Sans test (9)

`Todo.renamed` (6, méthode annoncée « post-MVP », non appelée) et `GetAccount` (3, cas d'usage
couvert seulement par le smoke HTTP). À couvrir quand `renamed` sert, ou à retirer.
