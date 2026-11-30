#!/usr/bin/env bash
# Hooks UserPromptSubmit et PreToolUse de Claude Code (.claude/settings.json du kit) : ils écrivent
# le journal d'événements du pilote (harness/evenement.sh), lu par l'UI Foyer.
#
#   UserPromptSubmit  un prompt qui commence par /foyer-status, /foyer-next, /foyer-bascule ou
#                     /foyer-demarrer  → commande <nom>. Rien d'autre du prompt n'est gardé.
#   PreToolUse        un sous-agent foyer-<rôle>               → role <rôle>
#                     l'outil Skill, ou la lecture d'un skills/<nom>.md du cœur Foyer → skill <nom>
#
# Sort TOUJOURS en code 0, sans rien écrire sur la sortie : un journal ne bloque jamais l'agent.
# Les noms de champs suivent la documentation des hooks de Claude Code (prompt, tool_name,
# tool_input) ; non prouvés sur un vrai tour sans jeton de modèle (gate `ui-foyer`).
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
command -v node >/dev/null 2>&1 || exit 0
extrait="$(node -e '
  let s = ""; process.stdin.on("data", d => s += d).on("end", () => {
    let e; try { e = JSON.parse(s); } catch { return; }
    const sortir = (type, nom) => process.stdout.write(type + " " + nom + "\n");
    if (typeof e.prompt === "string") {
      const m = /^\s*\/(foyer-(?:status|next|bascule|demarrer))(?=\s|$)/.exec(e.prompt);
      if (m) sortir("commande", m[1]);
      return;
    }
    const outil = e.tool_name, entree = e.tool_input || {};
    if (outil === "Task" || outil === "Agent") {
      const m = /^foyer-([a-z0-9-]+)$/.exec(String(entree.subagent_type || ""));
      if (m) sortir("role", m[1]);
    } else if (outil === "Skill") {
      const nom = String(entree.skill || entree.command || entree.name || "");
      if (/^[a-z0-9-]+$/.test(nom)) sortir("skill", nom);
    } else if (outil === "Read") {
      const m = /(?:^|\/)skills\/([a-z0-9-]+)\.md$/.exec(String(entree.file_path || ""));
      if (m) sortir("skill", m[1]);
    }
  });' 2>/dev/null)" || exit 0
if [ -n "$extrait" ]; then
  read -r type nom <<<"$extrait"
  bash "$ROOT/harness/evenement.sh" "$type" "$nom" >/dev/null 2>&1 || true
fi
exit 0
