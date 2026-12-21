"""Verdict du gate `dast` (harness/run-dast.sh) : bibliothèque standard seule, échoue FERMÉ.

    python3 -I harness/dast/verdict.py <dossier du rapport> <mode> <persistance> <durée> <acceptes.txt>

Le dossier porte `zap.sarif` (constats de ZAP) et `cible.txt` (journal du serveur : une ligne
d'accès par réponse, src/http/mod.rs). Les règles hors du tri et les statuts lus au journal sont
jugés par `harness/dast_verdict.py`, commun aux trois kits : rouge sur une règle hors du tri, sur
une réponse 5xx, et quand aucune réponse n'est lue (échec fermé). Ce fichier n'ajoute que ce qui
est propre à Rust : une panique coupe la connexion sans écrire de réponse, elle se lit à part
(`panicked at`) ; et le journal doit montrer le démarrage du serveur.
"""
import collections
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import dast_verdict  # noqa: E402  (harness/dast_verdict.py, commun aux trois kits)


def main(sortie, mode, persistance, duree, acceptes_txt):
    try:
        runs = json.load(open(os.path.join(sortie, "zap.sarif"), encoding="utf-8"))["runs"]
    except (OSError, ValueError, KeyError, TypeError) as e:
        print("dast : 🔴 rapport illisible (%s)" % e)
        return 1
    try:
        journal = open(os.path.join(sortie, "cible.txt"), encoding="utf-8", errors="replace").read()
    except OSError:
        print("dast : 🔴 journal de la cible absent : les réponses ne peuvent pas être comptées")
        return 1
    if "écoute sur" not in journal:
        print("dast : 🔴 journal de la cible sans démarrage du serveur")
        return 1
    resultats = [r for run in runs for r in run.get("results", [])]
    par_niveau = collections.Counter(r.get("level", "?") for r in resultats)
    regles = sorted({r.get("ruleId", "?") for r in resultats})
    acceptes = {l.split()[0] for l in open(acceptes_txt, encoding="utf-8") if l.strip() and not l.startswith("#")}
    hors_tri = [r for r in regles if r not in acceptes]
    statuts = dast_verdict.codes(journal)
    raisons = dast_verdict.raisons_du_rouge(statuts, hors_tri)
    paniques = journal.count("panicked at")
    if paniques:
        raisons.append("%d panique(s) de la cible" % paniques)
    for r in hors_tri:
        texte = next((x.get("message", {}).get("text", "") for x in resultats if x.get("ruleId") == r), "")
        print("  ✗ règle %s hors du tri : %s" % (r, (texte.splitlines() or [""])[0][:100]))
    for r in raisons:
        if not r.startswith("règle "):
            print("  ✗ %s (harness/rapports/%s/cible.txt)" % (r, os.path.basename(sortie.rstrip("/"))))
    print("dast : %s ZAP %s sur %s, %d constat(s) (%s), %d règle(s) ; réponses de la cible : %s — harness/rapports/%s/zap.sarif, %s s"
          % ("🔴" if raisons else "🟢", mode, persistance, sum(par_niveau.values()),
             ", ".join("%s %d" % kv for kv in sorted(par_niveau.items())) or "aucun", len(regles),
             ", ".join("%sxx %d" % kv for kv in sorted(statuts.items())) or "?", os.path.basename(sortie.rstrip("/")), duree))
    return 1 if raisons else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:6]) if len(sys.argv) == 6 else 2)
