#!/usr/bin/env bash
# CI local — rejoue tous les gates dans l'ordre (mêmes commandes qu'en CI, DRY).
# Les gates montent eux-mêmes ce qu'il leur faut : le MySQL `todo-mysql` (127.0.0.1:13306, login
# applicatif sans privilège `kit_php_app`), les images, vendor/.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

run() { echo ""; echo "▶ $*"; "$@"; }
# KIT_K8S=0 saute le gate k8s (cluster k3d jetable, plusieurs minutes) et le dit en fin de passage.
KIT_K8S="${KIT_K8S:-1}"
case "$KIT_K8S" in 0|1) ;; *) echo "KIT_K8S doit valoir 0 ou 1 (reçu : $KIT_K8S)" >&2; exit 2 ;; esac
non_joues=()

# 1. Plancher + structurel (G1/G2/H1/C1/D1).
run bash "$ROOT/harness/run-verify.sh"
run bash "$ROOT/harness/run-plancher.sh"     # plancher mécanique : secrets, SBOM CycloneDX ; SCA en rapport de jalon
run bash "$ROOT/harness/run-lint.sh"         # lint : rapport de jalon, jamais bloquant
run bash "$ROOT/harness/run-sast.sh"         # SAST Opengrep, plancher : échec fermé (harness/sast_verdict.py)
run bash "$ROOT/harness/sast-autotest.sh"    # témoins : chaque règle signale ses témoins ; exceptions refusées ; rien de sauté
run python3 -I "$ROOT/harness/tests_harnais.py"  # tests du harnais (verdicts SAST/DAST, contrat servi, P1), bibliothèque standard
run bash "$ROOT/harness/run-architecture.sh"   # sens des dépendances entre couches, cliquet des écarts hérités

# 2. Contrat : client TYPÉ api.ts à jour vs OpenAPI (anti-drift, image node).
run bash "$ROOT/harness/run-contract.sh"
run bash "$ROOT/harness/front-autotest.sh"  # témoins : un octet d'écart, une opération non générée rougissent le gate contrat

# 3. Tests domaine + application (sans DB).
run bash "$ROOT/harness/run-trace-sec.sh"   # chaque exigence SEC-Kxx (kit) et SEC-xxx (projet) citée par un test
run bash "$ROOT/harness/run-phpunit.sh"
run bash "$ROOT/harness/mutants-autotest.sh" # le gate `mutants` est testé (tué, survivant, orphelin, sélection vide…)
run bash "$ROOT/harness/run-mutants.sh"     # mutants déclarés, tirés des exigences SEC-Kxx et des règles suivies

# 4. Intégration (MySQL réel, login sans privilège ; migrations, cloisonnement CQRS et Doctrine).
run bash "$ROOT/harness/run-integration.sh"

# 5. E2E smoke HTTP (serveur PHP réel + MySQL).
run bash "$ROOT/harness/e2e-smoke.sh"        # adaptateur HTTP vanilla (jeton porteur)
run bash "$ROOT/harness/e2e-apiplatform.sh"  # adaptateur HTTP de référence : API Platform (session + jeton)
run bash "$ROOT/harness/e2e-oidc.sh"        # identité déléguée (Keycloak dev), apiplatform ; vanilla refusé (ADR-005)

# 5 ter. Protection par personne (ADR-002, foyer#59) : mêmes gates, mêmes noms que kit-actix.
run bash "$ROOT/harness/e2e-chiffrement.sh" # port Chiffreur, trois variantes, OpenBao dev (foyer#28)
run bash "$ROOT/harness/e2e-restauration-cle.sh" # perte d'OpenBao : clé maîtresse restaurée depuis le dépôt (ADR-002)
run bash "$ROOT/harness/e2e-coffre-serveur.sh"   # OpenBao serveur : amorçage, AppRole, coupure d'accès, descellement (ADR-002)
run bash "$ROOT/harness/e2e-effacement.sh"       # par-personne : rotation + rewrap, effacement, sauvegardes restaurées (ADR-002)

# 5 bis. Sécurité outillée au plancher (décision du PO du 2026-12-02, étendue à kit-php le 2026-12-20).
run bash "$ROOT/harness/run-mutation.sh"     # mutation (Infection) : rouge sous harness/mutation/seuil.txt
run bash "$ROOT/harness/run-fuzz.sh"        # fuzz du contrat (Schemathesis), apiplatform et vanilla : aucune erreur 5xx
run env DAST_HTTP=apiplatform bash "$ROOT/harness/run-dast.sh"  # DAST actif (ZAP) contre la cible jetable : rouge hors du tri, ou sur une 5xx
run env DAST_HTTP=vanilla bash "$ROOT/harness/run-dast.sh"      # idem, second adaptateur HTTP

# 6. Régression visuelle (Chromium, goldens). VISUAL_MODE=compare par défaut.
run bash "$ROOT/harness/e2e-maquette.sh"     # maquette cliquable : front seul sur le contrat simulé (foyer#82)
run bash "$ROOT/harness/run-visual.sh"
run bash "$ROOT/harness/run-demo.sh"         # doc vivante : le parcours de référence filmé, vitrine assemblée (bloquant)

# 7. Répétition locale du déploiement sur hébergement infogéré (cible jetable + MariaDB) :
#    deployer.sh joué deux fois, puis les smokes pour chaque combinaison d'adaptateurs.
run bash "$ROOT/harness/repeter-deploiement.sh"

# 8. Architecture Sluis : k3s jetable (k3d), deux zones, OpenBao en raft, image non-root scannée,
#    seconde barrière sur la base du cluster, perte totale reconstruite (ADR-006).
if [ "$KIT_K8S" = 1 ]; then
  run bash "$ROOT/harness/e2e-k8s.sh"
else
  echo ""; echo "⏭ k8s non joué (KIT_K8S=0) : architecture Sluis non prouvée par cette CI."; non_joues+=(k8s)
fi

echo ""
if [ "${#non_joues[@]}" -gt 0 ]; then
  echo "CI: 🟢 les gates joués sont verts ; non joué(s) : ${non_joues[*]}."
else
  echo "CI: 🟢 tous les gates bloquants sont verts."
fi
