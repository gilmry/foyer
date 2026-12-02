# tools/gates/

Implémentation exécutable du skill **`skills/gates.md`**. Ce dossier
porte le *comment* ; le skill porte le *pourquoi* et où passe la ligne
enforcement/guidance — lisez-le en premier.

## Contenu

- `TOOLS.md` — comparatif d'outils par gate, justifié selon le veto
  lexicographique (altérité → réversibilité → érosion → coût), et
  annexe dédiée à la sélection de l'agrégateur.
- `gitlab/`, `github/workflows/` — templates par stack : Rust, Java,
  Python, Next.js/Astro/Svelte, PHP (Symfony/Drupal), PowerShell, C#,
  migrations PostgreSQL.
- `trace_sec.py` (et `test_trace_sec.py`) — gate `trace-sec` : chaque exigence
  `SEC-xxx` du modèle de menaces est citée par un test. Contrairement aux
  templates, c'est un outil prêt à l'emploi (stdlib), copié à l'identique dans le
  `harness/` des trois kits (socle) ; le pourquoi est dans `skills/cycle-dev.md`.
- `workstation/` — gates de poste (pre-commit), secrets uniquement en
  bloquant, le reste délégué aux hooks natifs de chaque écosystème.

## Statut

Templates génériques, pensés pour être copiés dans un projet consommateur
(KoproGo ou autre) et adaptés à ses stacks réels — pas pour tourner tels
quels sur ce dépôt de méthodologie.
