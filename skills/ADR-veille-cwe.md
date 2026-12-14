# ADR — Veille CWE-CAPEC : chaque mutant déclaré se rattache à une faiblesse connue

- **Statut** : **proposé**, sur la lettre de mission validée par le PO le 2026-12-05. Il a été amendé à la relecture : outil en Python, pas de génération de code, statut calculé et non stocké. Rédaction de l'Architecte Solution.
- **Date** : 2026-12-05
- **Périmètre** : `tools/cwe/` ; le champ facultatif `cwe` / `capec` des catalogues `tests/mutants/catalogue.toml` des kits et de leurs projets dérivés ; le persona [AppSec](../personas/appsec.md), gardien des `SEC-xxx`.
- **Prolonge** : [ADR-mutants-declares.md](ADR-mutants-declares.md). Une exigence est tenue quand un de ses mutants est tué ; cet ADR dit **quelles faiblesses** ces mutants couvrent.
- **Irréversible** : non.

## Contexte

Les mutants déclarés prouvent les exigences que les gardiens ont écrites. Ils ne disent pas ce qui manque : une faiblesse que personne n'a pensé à écrire n'a ni exigence ni mutant. MITRE publie deux catalogues ouverts et sans clé :

- CWE, les faiblesses : 984 dans la version 4.21 ;
- CAPEC, les schémas d'attaque : version 3.9.

Le Top 25 annuel (vue CWE-1435 pour 2025) en tire les plus fréquentes.

La lettre de mission proposait des crates Rust, une génération automatique de mutants et un statut écrit dans le catalogue. La relecture a retenu un autre périmètre :

- **Python dans `tools/`**, comme `scripts/`, pour que les trois kits l'utilisent sans chaîne Rust ;
- **aucune génération de code** : un mutant n'a de valeur que s'il casse le code comme un défaut réel le casserait, et seul le gardien sait où ;
- **le catalogue existant reçoit deux clés**, sans nouveau fichier `mutants.toml` ;
- **le statut est calculé** à partir du dernier rapport du gate, jamais stocké, pour qu'il ne puisse pas dériver de la réalité ;
- **une liste de faiblesses applicables par kit** : rapportée aux 984 faiblesses, la couverture plafonnerait vers 2 % et ne dirait rien ;
- seuls l'index réduit et le journal sont versionnés ; les catalogues complets (environ 10 Mo) restent dans un cache local.

## Décision

1. **`tools/cwe/donnees/applicables.toml`** décide chaque entrée du Top 25. Une faiblesse est applicable aux kits ou **exclue avec sa raison** : les sept faiblesses mémoire ne concernent pas des langages à mémoire sûre et restent du ressort de l'analyse des dépendances. La liste ajoute les faiblesses que les campagnes de mutants ont réellement trouvées. Les gardiens la relisent ; une faiblesse y entre avant d'avoir un mutant.
2. **`python3 -I tools/cwe/veille.py sync`** ne télécharge que si la version a changé. Il écrit l'écart (faiblesses ajoutées, retirées, modifiées) dans `journal-cwe.md`. Une faiblesse applicable **dépréciée** ou **disparue** rend la commande rouge : on la remplace dans `applicables.toml`, puis dans les catalogues qui la tracent.
3. **Un mutant trace ses faiblesses** : `cwe = ["CWE-n"]`, et facultativement `capec`. Le gate `mutants` ignore ces clés. **`statut`** est rouge si une trace est mal formée, non applicable au kit ou dépréciée.
4. **Une faiblesse est couverte** quand au moins un mutant qui la trace a été **tué** au dernier rapport. Un mutant non joué ou survivant ne couvre rien. Le vocabulaire reste celui du gate : tué, survivant, invalide, orphelin.
5. **`proposer`** écrit, pour les faiblesses orphelines, un candidat par **famille** de mutants (`familles.toml` : la faute en une phrase, le geste, le gate). Le gardien l'instancie dans son code, choisit les tests, relit et recopie. Le fichier de candidats n'est lu par aucun gate, et ses champs « À INSTANCIER » rendraient le gate rouge s'ils étaient recopiés tels quels.
6. **La couverture n'est pas un gate bloquant.** C'est une mesure, pour la revue de l'AppSec et pour le dossier de preuves de chaque release (#93). Seul ce qui est faux est rouge : une trace mal formée ou une faiblesse dépréciée.

## Conséquences

- Chaque survivant devenu story peut citer sa faiblesse et ses schémas d'attaque. Un auditeur ou un assureur lit alors « CWE-639, prouvée par trois mutants tués à la release X » au lieu d'un score global.
- Une montée de version du catalogue MITRE devient un événement suivi. Le premier relevé l'a montré : **CWE-613, que traçait le survivant de session de la campagne du 2026-12-05, est dépréciée en 4.21**. Elle est remplacée par CWE-1464 et CWE-1463.
- L'applicabilité est décidée **par kit**, pas par produit. Un produit sans téléversement voit CWE-434 orpheline. Une exclusion par projet reste à décider (voir ci-dessous).
- La liste et les familles se tiennent à la main : environ quarante entrées, relues par l'AppSec.

## Recette (2026-12-05)

- **Catalogue réel d'un projet dérivé** : le facturier Rust de kit-actix, 25 mutants, tous tués par le gate le même jour.
- **Traces posées à la main** : 22 mutants tracés, 18 CWE applicables couvertes sur 38 ; trois règles métier (arrondi, document émis, devis expiré) ne tracent aucune CWE.
- **Sensibilité** : les tests rejouent une montée de version simulée (4.20 vers 4.21) où une CWE tracée devient dépréciée. `sync` et `statut` passent au rouge.
- **Durée** : `statut` et `proposer` prennent moins d'une seconde ; les 16 tests, 0,04 s. Le premier `sync` réel télécharge environ 14 Mo.
- **Ce qui n'est pas prouvé** : les traces ont été **posées à la main** par l'Architecte Solution à partir des notes des mutants. L'outil ne les a pas trouvées seul et l'AppSec doit les relire. Aucun candidat proposé n'a encore été instancié.

## Ce qui reste ouvert

- L'exclusion d'une faiblesse **par projet**, quand le produit n'a pas la fonction en cause. Ce serait une clé dans le catalogue du projet, avec sa raison.
- Le branchement dans le dossier de preuves par release (#93).
- Le passage de `sync` dans une CI planifiée qui ouvre une issue à chaque nouvelle version. Les minutes de CI sont payantes : à arbitrer.
