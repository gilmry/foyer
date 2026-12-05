# Veille CWE-CAPEC : relier les mutants déclarés aux faiblesses connues

`tools/cwe/` suit les catalogues de MITRE : [CWE](https://cwe.mitre.org) pour les faiblesses logicielles et [CAPEC](https://capec.mitre.org) pour les schémas d'attaque. L'outil dit, pour un projet dérivé d'un kit, **quelles faiblesses applicables sont prouvées par un mutant tué** et lesquelles ne le sont pas encore. La décision est dans [`skills/ADR-veille-cwe.md`](../../skills/ADR-veille-cwe.md), qui prolonge [`ADR-mutants-declares.md`](../../skills/ADR-mutants-declares.md).

L'outil ne génère aucun code. Il **propose des familles de mutants** ; le gardien du projet les ancre dans son code, les relit et les recopie dans le catalogue. Un candidat n'est jamais un mutant déclaré.

## Commandes

Elles demandent Python 3.11 ou plus récent et la bibliothèque standard seule. Lancer avec `-I`.

| Commande | Effet |
|---|---|
| `python3 -I tools/cwe/veille.py sync` | Demande la version du catalogue CWE, ne télécharge que si elle a changé, écrit l'écart dans `donnees/journal-cwe.md` et refait `donnees/index.json`. |
| `python3 -I tools/cwe/veille.py sync --hors-ligne` / `index` | Refait l'index depuis le cache, sans réseau. |
| `python3 -I tools/cwe/veille.py verifier` | Vérifie `applicables.toml` et `familles.toml` : formes, doublons, une phrase par faute. |
| `python3 -I tools/cwe/veille.py statut <projet> --kit fastapi\|actix\|php` | Couverture par exigence : mutants, tués, survivants, non joués et CWE tracées. Donne aussi les CWE applicables orphelines et les mutants sans `cwe`. |
| `python3 -I tools/cwe/veille.py proposer <projet> --kit … [--sortie tests/mutants/candidats.toml]` | Un candidat par famille pour les CWE orphelines, avec `fichier`, `avant` et `apres` « À INSTANCIER ». Aucun gate ne lit ce fichier. |
| `python3 -I tools/cwe/tests/test_veille.py` | Tests, sans réseau, dont une montée de version simulée de bout en bout. |

Codes de sortie :

- **0** : vert.
- **1** : écart. Une CWE applicable est dépréciée ou absente du catalogue, un mutant trace une CWE mal formée, non applicable ou dépréciée, ou une donnée est fausse.
- **2** : source injoignable et aucun cache.
- **3** : projet sans catalogue.

## Ce qui est versionné, ce qui ne l'est pas

| Fichier | Versionné | Rôle |
|---|---|---|
| `donnees/applicables.toml` | oui | Les faiblesses applicables aux kits. Le Top 25 2025 (vue CWE-1435) est décidé entrée par entrée ; une faiblesse exclue l'est **avec sa raison** (mémoire sûre, par exemple). |
| `donnees/familles.toml` | oui | Pour chaque famille : quoi casser (`faute`), le geste (`forme`), le gate qui doit le voir. |
| `donnees/index.json` | oui | L'index réduit : chaque CWE applicable, son nom, son statut et ses CAPEC nommées, avec la notice MITRE. |
| `donnees/journal-cwe.md` | oui | Une section par montée de version ; ⚑ marque une faiblesse applicable. |
| `~/.cache/foyer/cwe/` (`FOYER_CWE_CACHE`) | **non** | Les catalogues complets, environ 10 Mo par version pour CWE et 4 Mo pour CAPEC. |

## Dans le catalogue de mutants d'un projet

Deux clés facultatives s'ajoutent à un mutant. Le gate `mutants` les ignore :

```toml
[[mutant]]
id = "M-SEC-session-echue"
protege = "SEC-session"
cwe = ["CWE-1464"]          # une ou plusieurs, forme CWE-<n>
capec = ["CAPEC-593"]       # facultatif ; sinon l'index donne celles que MITRE lie à la CWE
...
```

Une CWE n'est **couverte** que si un mutant qui la trace a été **tué** au dernier rapport du gate (`rapports/mutants/mutants.json`). Un mutant non joué ou survivant ne couvre rien. Le **statut est calculé** à chaque appel : rien n'est stocké dans le catalogue.

## Sources et licence

- **CWE** : API REST `https://cwe-api.mitre.org/api/v1/`, sans clé. On lit `cwe/version` puis `cwe/weakness/all`. Une réponse tronquée est retentée ; rien de partiel n'entre dans le cache.
- **CAPEC** : l'API répond 403 ; on lit le XML publié, `https://capec.mitre.org/data/xml/capec_latest.xml`. Un document qui porte un `DOCTYPE` ou une `ENTITY` est refusé, ce qui ferme l'entité externe et l'expansion d'entités.
- CWE™ et CAPEC™ sont des marques de The MITRE Corporation. Les extraits (noms et liens) sont reproduits selon leurs [conditions d'utilisation](https://cwe.mitre.org/about/termsofuse.html) ; la notice est recopiée dans `index.json`.

## Ajouter un catalogue source

Un catalogue est une classe de `noyau/sources.py` avec `nom`, `version()` et `contenu()`, sur le modèle de `CatalogueCWE`. Le domaine (`noyau/domaine.py`) ne voit que des listes de dictionnaires et ne fait aucune entrée-sortie. Un nouveau catalogue ajoute donc un adaptateur, un appel dans `sync` et un faux dans les tests.

## Premier relevé (2026-12-05)

- **Catalogues** : CWE 4.21, 984 faiblesses ; CAPEC 3.9.
- **Constat au premier index** : **CWE-613 (session échue) est dépréciée**. C'est la CWE que traçait le survivant de la campagne de mutants du jour. Elle est remplacée par CWE-1464 et CWE-1463 (voir le journal).
- **Recette sur le facturier Rust dérivé de kit-actix** : 22 mutants sur 25 tracés à la main, rapport du gate lu. Résultat : **18 des 38 CWE applicables couvertes par un mutant tué**. Les 20 orphelines donnent 17 candidats ; certaines ne concernent pas ce produit, qui n'a ni téléversement ni appel sortant.
