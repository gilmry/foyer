---
titre: La retouche UX, quand l'écran qui émerge du domaine gêne
resume: Le domaine d'abord, l'écran ensuite, la retouche à la fin. Libre dans l'îlot, arbitrée à la frontière du domaine, gardée par trois verrous. Une exploration en amont entre par le rétrofit.
sources: skills/retouche-ux.md, skills/ADR-retouche-ux.md, skills/migration-projet-existant.md
---
# La retouche UX

Le domaine d'abord, l'écran ensuite, **la retouche à la fin**.

Les outils qui objectivent : l'**utilisateur réel devant l'écran**, et les **gates du kit** rejoués à chaque sauvegarde.

---
## L'ordre de Foyer

1. **Le domaine** : conception BMAD, avec le chercheur UX en phase A.
2. **Le contrat** OpenAPI, qui en découle.
3. **L'UI émerge** : un îlot mobile first, sur le client généré ; le gate `contrat` garantit qu'elle ne contredit pas le contrat.
4. **La retouche UX**, si cet écran gêne l'utilisateur.
5. **Les gates**, puis la livraison.

Pas de vibe coding **en amont** : l'écran ne façonne pas le domaine.

---
## Libre dans l'îlot, arbitrée à la frontière

| La retouche touche | Effet |
|---|---|
| composants, styles, libellés, enchaînement des écrans | **libre** : rechargement à chaud, voyant vert, commit |
| contrat, domaine, application, migrations | **arbitrage** |

À la frontière, on ne code pas : on rédige une **demande de changement de domaine**. Elle repart en conception, devient une story, passe par le cycle-dev et les gates.

---
## L'atelier : un mode de chaque kit

- l'**agent** dans un terminal web ;
- le **front** en rechargement à chaud, le **back** sous surveillance ;
- un **voyant** qui rejoue les gates structurels à chaque sauvegarde ;
- la page de pilotage : terminal, application en **mobile**, tablette ou bureau, journaux.

---
## Trois verrous, pas une consigne

1. **Le voyant** : un rouge se voit tout de suite.
2. **L'agent ne termine pas son tour en rouge** : hook de fin de tour ; après quelques refus, l'humain tranche.
3. **Rien ne se committe en rouge** : hook `pre-commit` ; la CI et la livraison rejouent les mêmes gates.

Hors garantie, nommé : la qualité de la retouche. C'est l'utilisateur qui la juge.

---
## Explorer en amont : par le rétrofit

Foyer ne fournit pas d'outil d'exploration. Une exploration faite **avant le domaine**, avec n'importe quel outil, est un **projet existant**.

Elle entre par le rétrofit complet : diagnostic, harnais, golden master, extracteur de couches, contrat figé, strangler. Son journal d'intentions sépare la **règle voulue** du **comportement accidentel**.

---
## Les garde-fous

- **Altérité** : données fictives uniquement ; l'utilisateur regarde l'écran, il ne donne pas ses données.
- **Réversibilité** : l'atelier ne livre rien ; chaque retouche est un commit.
- **Le jeton de l'agent** : ports en `127.0.0.1`, workspace seul, non root, secret en mémoire seulement, réseau sortant borné.
