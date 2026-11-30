#!/usr/bin/env bash
# Ce qu'un projet dérivé a manqué de son kit depuis son origine (pilote/ADR-evolution-des-kits.md,
# foyer#70). Lecture seule : ne touche ni au dépôt Foyer, ni au projet.
#
#   bash pilote/kit-depuis.sh <kit> <commit d'origine> [<projet>]
#     <kit>               kit-actix | kit-fastapi | kit-php   (ligne « Kit d'origine » du registre)
#     <commit d'origine>  le commit Foyer noté au registre (ou reconstitué)
#     <projet>            facultatif : le dossier du projet dérivé, pour comparer son socle
#
# Sortie, une ligne par fait, préfixée de son type (lisible par un agent comme par un humain) :
#   correctif-kit   une entrée 🔒 du journal ajoutée depuis l'origine → signal `correctif-kit`
#                   (pilote/signaux.md) : exploitation, E1bis, skill correctif-securite
#                   (marquée [cassant : arbitrage] si l'entrée est aussi ⚠️)
#   cassant         une entrée ⚠️ (sans 🔒) → phase K de la porte release, arbitrage avant de reprendre
#   facultatif      une entrée ➕ → phase K, proposition que le projet adopte, adapte ou refuse
#   socle           un fichier du socle changé dans le kit depuis l'origine → remplacé en bloc en K1
#   socle-projet    un fichier du socle que le PROJET a modifié (son socle.sha256) → arbitrage en K1
#   resume          le compte de chaque type
# Le type vient du marqueur de l'entrée, que les mainteneurs du kit écrivent dans Foyer ; le texte
# de l'entrée n'est que rapporté, il ne choisit rien.
#
# Codes de sortie : 0 rien à reprendre · 10 quelque chose à reprendre · 2 usage ou origine invalide.
set -euo pipefail
FOYER="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KIT="${1:-}"; ORIGINE="${2:-}"; PROJET="${3:-}"
usage() { echo "usage : bash pilote/kit-depuis.sh <kit-actix|kit-fastapi|kit-php> <commit d'origine> [<projet>]" >&2; exit 2; }
[ -n "$KIT" ] && [ -n "$ORIGINE" ] || usage
[[ "$KIT" =~ ^kit-[a-z0-9-]+$ ]] && [ -d "$FOYER/$KIT" ] || { echo "kit inconnu : $KIT" >&2; exit 2; }
[[ "$ORIGINE" =~ ^[0-9a-f]{7,40}$ ]] || { echo "origine illisible : $ORIGINE (un commit Foyer, en hexadécimal)" >&2; exit 2; }
git -C "$FOYER" cat-file -e "$ORIGINE^{commit}" 2>/dev/null \
  || { echo "origine introuvable dans le dépôt Foyer : $ORIGINE (git fetch ?)" >&2; exit 2; }

n_cor=0; n_cas=0; n_fac=0; n_soc=0; n_sp=0

# Entrées du journal ajoutées depuis l'origine : lignes « +- <marqueur> » du diff.
while IFS= read -r ligne; do
  titre="$(printf '%s' "$ligne" | sed -E 's/^\+- [^ ]+ //; s/\*\*//g' | cut -c1-140)"
  case "$ligne" in
    '+- 🔒⚠️'*) echo "correctif-kit  $titre [cassant : arbitrage]"; n_cor=$((n_cor + 1)) ;;
    '+- 🔒'*) echo "correctif-kit  $titre"; n_cor=$((n_cor + 1)) ;;
    '+- ⚠️'*) echo "cassant        $titre"; n_cas=$((n_cas + 1)) ;;
    '+- ➕'*) echo "facultatif     $titre"; n_fac=$((n_fac + 1)) ;;
  esac
done < <(git -C "$FOYER" diff "$ORIGINE" HEAD -- "$KIT/EVOLUTIONS.md" | grep -E '^\+- (🔒|⚠️|➕)' || true)

# Fichiers du socle (liste du kit courant) changés depuis l'origine.
if [ -f "$FOYER/$KIT/socle.txt" ]; then
  while IFS= read -r f; do
    if ! git -C "$FOYER" diff --quiet "$ORIGINE" HEAD -- "$KIT/$f" 2>/dev/null; then
      echo "socle          $f"; n_soc=$((n_soc + 1))
    fi
  done < <(grep -vE '^[[:space:]]*(#|$)' "$FOYER/$KIT/socle.txt")
fi

# Socle du projet : fichiers modifiés par le projet lui-même (règle K1, sur SON socle.sha256).
if [ -n "$PROJET" ]; then
  [ -d "$PROJET" ] || { echo "projet introuvable : $PROJET" >&2; exit 2; }
  if [ -f "$PROJET/socle.sha256" ]; then
    while read -r empreinte chemin; do
      [ -n "${chemin:-}" ] || continue
      if [ ! -f "$PROJET/$chemin" ] || [ "$(sha256sum "$PROJET/$chemin" | cut -d' ' -f1)" != "$empreinte" ]; then
        echo "socle-projet   $chemin"; n_sp=$((n_sp + 1))
      fi
    done < "$PROJET/socle.sha256"
  else
    echo "socle-projet   (pas de socle.sha256 dans le projet : copié avant la règle K1 ; comparer à la main)"
    n_sp=$((n_sp + 1))
  fi
fi

echo "resume         correctif-kit=$n_cor cassant=$n_cas facultatif=$n_fac socle=$n_soc socle-projet=$n_sp (depuis $ORIGINE, HEAD $(git -C "$FOYER" rev-parse --short HEAD))"
[ $((n_cor + n_cas + n_fac + n_soc + n_sp)) -eq 0 ] && exit 0
exit 10
