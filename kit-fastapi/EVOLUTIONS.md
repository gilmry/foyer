# Journal des évolutions — kit-fastapi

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

- 🔒 **`deployer.sh` refuse un `ALWAYSDATA_SITE` qui ne désigne aucun site** (#41).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `faux-hebergeur.py`). La répétition locale
    (`harness/repeter-deploiement.sh`) gagne aussi son scénario : code du projet.
  - **Pourquoi** : un numéro de site inexistant faisait échouer le redémarrage une fois la base et
    l'utilisateur créés, et laissait l'hébergeur à moitié configuré.
  - **À faire** : remplacer les fichiers du socle. Aucune migration.
- **Agents et MCP** (#65) : **en pause**, sa forme va changer. Ne pas reporter.

## 2026-11-18

- ➕ **Création de la base et du site par l'API de l'hébergeur, retour arrière par `revenir.sh`**
  (d21a88c, #44).
  - **Zone** : socle (`hebergeur.py`, `hebergeur.sh`, `revenir.sh`, `faux-hebergeur.py`) et code du
    projet (`deployer.sh`).
  - **À faire** : remplacer le socle, puis reporter dans `deployer.sh` l'appel aux gestes communs.
- 🔒 **Le corps refusé est lu avant la réponse 413** (7e32927).
  - **Zone** : code du projet (adaptateur HTTP).
  - **Pourquoi** : derrière le frontal de l'hébergeur, un refus envoyé sans lire le corps se perdait
    une fois sur huit. La limite de taille ne protégeait donc plus de façon fiable.
  - **À faire** : reporter dans tout projet déployé derrière un frontal. Le corps est lu jusqu'à
    1 Mio et 5 s au plus.
  - Le même commit ajoute le smoke public (`E2E_PROFIL=public`) : amélioration facultative.
- ⚠️ **Authentification, cloisonnement par propriétaire, déploiement infogéré** (ac67318, ADR-001).
  - **Zone** : code du projet.
  - **Ce qui casse** :
    - le contrat passe en 2.0.0 ;
    - chaque tâche porte un propriétaire ;
    - toute l'API demande une session ou un jeton porteur ;
    - les migrations sont tracées (`python -m app.migrate`) ;
    - FastAPI passe de 0.115.5 à 0.163.2, à cause d'alertes sur Starlette ;
    - les gates se connectent avec un login sans privilège.
  - **Conduite** :
    - avant : sauvegarde de la base, et décision du projet sur le propriétaire des données
      existantes ;
    - pendant : régénérer le client du front depuis le nouveau contrat, et jouer les migrations par
      l'outil ;
    - après : rejouer tous les gates ;
    - retour arrière : la version précédente et la sauvegarde.
  - La montée de FastAPI est un correctif de sécurité en soi. Un projet qui ne reprend pas
    l'authentification la reporte quand même.
