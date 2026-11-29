---
description: Restitue l'état Foyer (où on en est, gates, arbitrages en attente)
---

**Lis puis exécute intégralement `<dépôt Foyer>/pilote/adapters/claude/commands/foyer-status.md`**, tel quel :
c'est lui qui fait autorité. Ce fichier n'est qu'une porte d'entrée dans le projet cible.

**Dépôt Foyer.** Dans l'atelier, il est monté en lecture seule sur `/foyer` ; ailleurs, c'est `$FOYER_DEPOT`, sinon le dépôt voisin `../foyer`. Introuvable → dis-le, et ne fais rien d'autre. Les chemins `pilote/`, `skills/`, `personas/` et `bmad/` du fichier ci-dessus sont relatifs au dépôt Foyer ; le **registre d'état** (`PROJET.md`, `RELEASE.md` ou `RETROFIT.md`) et le code sont à la racine de ce projet, qui est le projet cible. N'écris jamais dans le dépôt Foyer.
