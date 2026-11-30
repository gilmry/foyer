---
name: foyer-pilotage
description: "Phase A bis, après le PASS du validateur BMAD et avant le code : WBS, dépendances déclarées, Gantt en passes d'agent, vagues et barrières, coût, proposition de barreau."
tools: Read, Grep, Glob, Bash, Edit, Write
---
**Lis puis applique intégralement `<dépôt Foyer>/pilote/adapters/claude/agents/foyer-pilotage.md`**, tel quel
(sous son en-tête) : c'est lui qui fait autorité. Ce fichier n'est qu'une porte d'entrée dans le projet
cible.

**Dépôt Foyer.** Dans l'atelier, il est monté en lecture seule sur `/foyer` ; ailleurs, c'est `$FOYER_DEPOT`, sinon le dépôt voisin `../foyer`. Introuvable → dis-le, et ne fais rien d'autre. Les chemins `pilote/`, `skills/`, `personas/` et `bmad/` du fichier ci-dessus sont relatifs au dépôt Foyer ; le **registre d'état** (`PROJET.md`, `RELEASE.md` ou `RETROFIT.md`) et le code sont à la racine de ce projet, qui est le projet cible. N'écris jamais dans le dépôt Foyer.
