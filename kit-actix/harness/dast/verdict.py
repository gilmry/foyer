"""Verdict du gate `dast` (harness/run-dast.sh) : bibliothèque standard seule, échoue FERMÉ.

    python3 -I harness/dast/verdict.py <dossier du rapport> <mode> <persistance> <durée> <acceptes.txt>

Le dossier porte `zap.sarif` (constats de ZAP) et `cible.txt` (journal du serveur, qui écrit une
ligne `réponse 5xx …` par erreur du serveur). Vert (0) seulement si le rapport se lit, que chaque
règle de ZAP est au tri, que le journal du serveur existe, et qu'il ne porte ni réponse 5xx ni
panique. Rouge (1) sinon.
"""
import collections
import json
import os
import re
import sys


def main(sortie, mode, persistance, duree, acceptes_txt):
    try:
        runs = json.load(open(os.path.join(sortie, "zap.sarif"), encoding="utf-8"))["runs"]
    except (OSError, ValueError, KeyError, TypeError) as e:
        print("dast : 🔴 rapport illisible (%s)" % e)
        return 1
    try:
        journal = open(os.path.join(sortie, "cible.txt"), encoding="utf-8", errors="replace").read()
    except OSError:
        print("dast : 🔴 journal de la cible absent : les réponses 5xx ne peuvent pas être comptées")
        return 1
    if "écoute sur" not in journal:
        print("dast : 🔴 journal de la cible sans démarrage du serveur")
        return 1
    resultats = [r for run in runs for r in run.get("results", [])]
    par_niveau = collections.Counter(r.get("level", "?") for r in resultats)
    regles = sorted({r.get("ruleId", "?") for r in resultats})
    acceptes = {l.split()[0] for l in open(acceptes_txt, encoding="utf-8") if l.strip() and not l.startswith("#")}
    hors_tri = [r for r in regles if r not in acceptes]
    erreurs = len(re.findall(r"^réponse 5xx ", journal, re.M))
    paniques = journal.count("panicked at")
    for r in hors_tri:
        texte = next((x.get("message", {}).get("text", "") for x in resultats if x.get("ruleId") == r), "")
        print("  ✗ règle %s hors du tri : %s" % (r, (texte.splitlines() or [""])[0][:100]))
    if erreurs or paniques:
        print("  ✗ %d réponse(s) 5xx et %d panique(s) de la cible (harness/rapports/%s/cible.txt)" % (erreurs, paniques, os.path.basename(sortie.rstrip("/"))))
    ok = not hors_tri and not erreurs and not paniques
    print("dast : %s ZAP %s sur %s, %d constat(s) (%s), %d règle(s), %d réponse(s) 5xx — harness/rapports/%s/zap.sarif, %s s"
          % ("🟢" if ok else "🔴", mode, persistance, sum(par_niveau.values()),
             ", ".join("%s %d" % kv for kv in sorted(par_niveau.items())) or "aucun", len(regles), erreurs, os.path.basename(sortie.rstrip("/")), duree))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:6]) if len(sys.argv) == 6 else 2)
