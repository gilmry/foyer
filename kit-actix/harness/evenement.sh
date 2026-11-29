#!/usr/bin/env bash
# Écrit un événement du pilote dans .foyer/evenements.jsonl (ADR-005 du kit, point 2) : une ligne
# JSON par événement, lue par l'UI Foyer (page de pilotage de l'atelier, puis le cockpit).
#
#   bash harness/evenement.sh <type> <nom> [statut]
#
#   type    liste fermée : commande | role | skill | gate | arbitrage
#   nom     ^[a-z0-9][a-z0-9-]{0,63}$ : un nom de commande, de rôle, de skill ou de gate, rien d'autre
#   statut  facultatif, liste fermée : vert | rouge | ouvert | tranche
#
# Le journal ne porte jamais de texte libre : ni prompt, ni jeton, ni contenu d'un signal. Tout
# argument hors de ces formes est refusé (exit 2) et rien n'est écrit. Le pilote (FOYER_PILOTE)
# et le harnais (AGENT_HARNAIS) suivent la même règle, et valent « inconnu » sinon.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JOURNAL="${FOYER_JOURNAL:-$ROOT/.foyer/evenements.jsonl}"

refus() { echo "evenement: refusé : $*" >&2; exit 2; }
[ $# -ge 2 ] && [ $# -le 3 ] || refus "usage : evenement.sh <type> <nom> [statut]"
type="$1"; nom="$2"; statut="${3:-}"
case "$type" in commande|role|skill|gate|arbitrage) ;; *) refus "type hors liste" ;; esac
[[ "$nom" =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] || refus "nom hors forme"
case "$statut" in ""|vert|rouge|ouvert|tranche) ;; *) refus "statut hors liste" ;; esac
mot() { [[ "${1:-}" =~ ^[A-Za-z0-9._-]{1,64}$ ]] && echo "$1" || echo inconnu; }
pilote="$(mot "${FOYER_PILOTE:-}")"; harnais="$(mot "${AGENT_HARNAIS:-}")"

ligne="{\"quand\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"harnais\":\"$harnais\",\"pilote\":\"$pilote\",\"type\":\"$type\",\"nom\":\"$nom\""
[ -n "$statut" ] && ligne="$ligne,\"statut\":\"$statut\""
mkdir -p "$(dirname "$JOURNAL")" || exit 1
# Une ligne courte, écrite en un seul appel en mode ajout : pas de ligne entrelacée entre écrivains.
printf '%s}\n' "$ligne" >> "$JOURNAL"
