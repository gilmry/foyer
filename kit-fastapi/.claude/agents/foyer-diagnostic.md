---
name: foyer-diagnostic
description: "Rétrofit, phase 0 : mesurer la dérive sur les 7 dimensions et la consigner, sans aucune extraction ni correction de métier."
tools: Read, Grep, Glob, Bash, Edit, Write
---
**Lis puis applique intégralement `<dépôt Foyer>/pilote/adapters/claude/agents/foyer-diagnostic.md`**, tel quel
(sous son en-tête) : c'est lui qui fait autorité. Ce fichier n'est qu'une porte d'entrée dans le projet
cible.

**Dépôt Foyer.** Dans l'atelier, il est monté en lecture seule sur `/foyer` ; ailleurs, c'est `$FOYER_DEPOT`, sinon le dépôt voisin `../foyer`. Introuvable → dis-le, et ne fais rien d'autre. Les chemins `pilote/`, `skills/`, `personas/` et `bmad/` du fichier ci-dessus sont relatifs au dépôt Foyer ; le **registre d'état** (`PROJET.md`, `RELEASE.md` ou `RETROFIT.md`) et le code sont à la racine de ce projet, qui est le projet cible. N'écris jamais dans le dépôt Foyer.
