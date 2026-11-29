# Journal des évolutions — kit-php

Ce journal dit ce qu'un projet dérivé de ce kit doit faire de chaque changement. La décision est
dans [`../pilote/ADR-evolution-des-kits.md`](../pilote/ADR-evolution-des-kits.md).

- **Catégories** : 🔒 **correctif de sécurité** (à reporter, par `skills/correctif-securite.md`) ·
  ➕ **amélioration facultative** · ⚠️ **changement cassant** (avec sa conduite).
- **Zone** : *socle* (fichier de [`socle.txt`](socle.txt), remplacé en bloc) ou *code du projet*
  (proposition, que le projet adopte, adapte ou refuse).
- Une PR qui change le kit ajoute ici son entrée si le changement compte pour un projet dérivé.
- Le journal est tenu à partir du 2026-11-14. Les entrées sont classées de la plus récente à la plus
  ancienne.

## Sur `dev`, pas encore sur `main`

Les correctifs #41 et #57 partent vers `main` par la PR #72.

- 🔒⚠️ **Empreinte des jetons porteurs en HMAC-SHA-256 sous la clé de l'instance** (#68, amendement
  de l'ADR-001).
  - **Zone** : code du projet (`TokenFingerprint`, émission, résolution et révocation des jetons,
    `Config`, deux adaptateurs HTTP).
  - **Pourquoi** : l'empreinte n'était qu'un SHA-256 nu. Une copie de la base suffisait pour
    vérifier un jeton candidat, ou rejouer les empreintes contre une autre instance.
  - **Ce qui casse** :
    - le secret de l'instance (`KIT_SECRET`) devient exigé par les **deux** adaptateurs HTTP, vanilla
      compris : sans lui, l'API répond 503 ;
    - le passage du SHA-256 nu au HMAC **révoque une fois tous les jetons existants** ;
    - changer le secret les révoque à nouveau.
  - **Conduite** :
    - avant : vérifier que le secret est posé sur le serveur (`deployer.sh` le tire s'il manque),
      et prévenir les clients à jeton ;
    - après : chaque client émet un nouveau jeton (`POST /api/tokens`) ;
    - retour arrière : la version précédente ; les jetons émis après la mise à jour n'y sont plus
      reconnus, il faut en réémettre.
- 🔒 **`deployer.sh` refuse un `ALWAYSDATA_SITE` qui ne désigne aucun site** (#41).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `faux-hebergeur.py`). La répétition locale
    (`harness/repeter-deploiement.sh`) gagne aussi son scénario : code du projet.
  - **Pourquoi** : un numéro de site inexistant faisait échouer le redémarrage une fois la base et
    l'utilisateur créés, et laissait l'hébergeur à moitié configuré.
  - **À faire** : remplacer les fichiers du socle. Aucune migration.

## 2026-11-18

- ➕ **Création de la base et du site par l'API de l'hébergeur, retour arrière par `revenir.sh`**
  (a5c4d08, #44).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `revenir.sh`, `faux-hebergeur.py`) et code du
    projet (`deployer.sh`).
  - **À faire** : remplacer le socle, puis reporter dans `deployer.sh` l'appel aux gestes communs.
- ➕ **Smoke public allégé et espacé** (925097b) : profil `E2E_PROFIL=public` des deux smokes. Code
  du projet.
- ⚠️ **API Platform de référence, authentification Symfony, déploiement infogéré** (79330ee,
  ADR-001).
  - **Zone** : code du projet.
  - **Ce qui casse** :
    - le contrat passe en 2.0.0, aligné sur API Platform : liste en tableau, `DELETE` → 204, erreurs
      au format problème, 422 ;
    - le défaut devient `TODO_HTTP=apiplatform` ;
    - l'adaptateur vanilla n'accepte plus que le jeton porteur ;
    - chaque tâche porte un propriétaire ;
    - les migrations sont tracées (`php bin/migrate.php`).
  - **Conduite** :
    - avant : sauvegarde de la base, et décision du projet sur le propriétaire des données
      existantes ;
    - pendant : régénérer le client du front depuis le nouveau contrat, et jouer les migrations par
      l'outil ;
    - après : rejouer tous les gates ;
    - retour arrière : le lien de version précédent (bascule atomique) et la sauvegarde.
