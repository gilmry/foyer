"""Verdict du gate `sast` (harness/run-sast.sh) : bibliothèque standard seule, échoue FERMÉ.

    python3 -I harness/sast/verdict.py <rapport SARIF> <acceptes.txt>

Vert (0) seulement si le rapport se lit, porte au moins un passage d'Opengrep, et que chaque
constat est couvert par une ligne « règle fichier nombre » du tri. Rouge (1) sinon : constat hors
du tri, nombre dépassé, rapport illisible ou vide, ligne du tri mal formée.
"""
import collections
import json
import sys


def main(sarif, acceptes_txt):
    try:
        runs = json.load(open(sarif, encoding="utf-8"))["runs"]
    except (OSError, ValueError, KeyError, TypeError) as e:
        print("sast : 🔴 rapport illisible (%s)" % e)
        return 1
    if not runs:
        print("sast : 🔴 rapport sans passage d'Opengrep")
        return 1
    vus = collections.Counter()
    for run in runs:
        for r in run.get("results", []):
            regle = r.get("ruleId", "?").rsplit(".", 1)[-1]
            try:
                uri = r["locations"][0]["physicalLocation"]["artifactLocation"]["uri"]
            except (KeyError, IndexError, TypeError):
                uri = "?"
            vus[(regle, uri.split("/src/", 1)[-1].lstrip("/"))] += 1
    acceptes = {}
    for n, ligne in enumerate(open(acceptes_txt, encoding="utf-8"), 1):
        champs = ligne.split("#", 1)[0].split()
        if not champs:
            continue
        if len(champs) != 3 or not champs[2].isdigit():
            print("sast : 🔴 %s, ligne %d mal formée (attendu « règle fichier nombre »)" % (acceptes_txt, n))
            return 1
        acceptes[(champs[0], champs[1])] = int(champs[2])
    hors_tri = [(k, n) for k, n in sorted(vus.items()) if n > acceptes.get(k, 0)]
    total = sum(vus.values())
    if hors_tri:
        for (regle, fichier), n in hors_tri:
            print("  ✗ %s %s : %d constat(s), %d accepté(s)" % (regle, fichier, n, acceptes.get((regle, fichier), 0)))
        print("sast : 🔴 %d constat(s), dont des constats hors du tri (harness/sast/acceptes.txt) — harness/rapports/sast/opengrep.sarif" % total)
        return 1
    print("sast : 🟢 %d constat(s), tous acceptés au tri — harness/rapports/sast/opengrep.sarif" % total)
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:3]) if len(sys.argv) == 3 else 2)
