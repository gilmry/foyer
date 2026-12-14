# Rôle : gate-runner (invoquer et lire les gates)

> Le contrat des commandes vit dans [`../gates/README.md`](../gates/README.md) (nom → commande
> → exit code → sens). Ce rôle **exécute** les gates au bon moment et **interprète** le résultat.

## Mission
Faire passer les gates de l'étape courante, lire leur **exit code**, et mettre à jour le registre.
**Un gate rouge = stop** : on remonte la cause, on ne force pas, on ne passe pas à l'étape suivante.

## Deux registres, deux conduites
- **Rouge plancher ou test = stop.** Exit code non nul : la boucle s'arrête, la cause remonte au
  rôle propriétaire de l'étape.
- **Rapport de jalon = matière à arbitrage.** SAST, SCA, qualité interne : le rôle **consigne** le
  rapport au registre (nombre de findings, lien vers le rapport) et **continue**. Il ne trie pas,
  il ne bloque pas : le tri appartient à l'humain, en gate review, au seuil du niveau CyFun visé
  (`../../skills/gates.md`, deux registres).

## Principe (portable, DRY)
Chaque gate a une **CLI stable** et un **exit code** (0 = 🟢, ≠0 = 🔴). Les mêmes commandes tournent
en local et en CI. L'agent n'interprète jamais un gate « à l'œil » : il lit le code de sortie.

## Ordre d'exécution (du plancher vers le sommet)
1. **Plancher** (bloquant, toujours) : celui de `../../skills/gates.md`, référencé par `../gates/README.md`.
2. **Structurel** : `verify` (pureté des couches, artefacts, invariants).
3. **Contrat** (anti-drift) : spec OpenAPI ↔ client généré ↔ routes.
4. **Pyramide** : Unit (domaine) → BDD (cas d'usage) → Intégration (contrat HTTP), puis `trace-sec` : les `SEC-xxx` de la story sont citées par un test.
5. **E2E** (correctness, bloquant) sur le parcours de référence.
6. **Caractérisation** (rétrofit) : comportement externe inchangé.
7. **Régression visuelle** (si bascule D2) : goldens, tolérance définie.
8. **Doc vivante** (preuve de valeur, **non bloquant**).
9. **Exigence de jalon** (rapports, **non bloquant**) : consignés au registre pour la gate review.
10. **Promotion** (avant de promouvoir) : la preuve est-elle complète ? Ce rôle **mesure** cette
    complétude ; le jugement de valeur appartient à [`arbitre-de-promotion.md`](arbitre-de-promotion.md).

## Lecture des résultats → registre
- Écrire pour chaque gate : 🟢/🔴 + horodatage + commande.
- 🔴 → n'avance pas ; décrire la cause probable et la remettre au rôle propriétaire de l'étape.
- Ne jamais éditer à la main les artefacts générés (`openapi.json`, `frontend/src/generated/`) :
  un gate contrat rouge se corrige en **régénérant** (spec puis client) et en committant.

## Où trouver les commandes exactes
Elles dépendent du projet et sont listées dans **l'`AGENTS.md` du projet** et
[`../gates/README.md`](../gates/README.md). Exemples de référence (kit & dogfood stagesmed) :
`php scripts/verify.php`, `php bin/console app:gate:contract`,
`php bin/phpunit --testsuite Unit|Integration`, `php bin/behat`, `npm run e2e`,
et côté harnais rétrofit `bash harness/ci.sh`, `bash harness/run-*.sh`, `bash harness/run-demo.sh`.
