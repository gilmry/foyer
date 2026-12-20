# Exigences du kit tenues autrement que par un test

| Id | Par quoi elle est tenue |
|---|---|
| SEC-K16 | analyse statique : règle `sql-construit-par-interpolation` de `harness/sast/regles.yml`, quatre occurrences triées dans `harness/sast/TRIAGE.md` (constante `self::TABLE`) ; fuzz du contrat et DAST actif, sans réponse 5xx |
