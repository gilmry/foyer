# Exigences du kit tenues autrement que par un test

| Id | Par quoi elle est tenue |
|---|---|
| SEC-K20 | analyse statique : règle `sql-construit-par-interpolation` de `harness/sast/regles.yml`, quatre occurrences triées dans `harness/sast/TRIAGE.md` ; fuzz et DAST actif du contrat, sans réponse 5xx |
| SEC-K21 | gates `fuzz` (Schemathesis, deux persistances, cible jetable), `dast` (ZAP actif) et `conformite` : aucune réponse 5xx ; le serveur journalise chaque 5xx (`journal_5xx`, `src/http/mod.rs`) et les verdicts les comptent |
