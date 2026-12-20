"""Verdict du gate `mutation` (harness/run-mutation.sh) : bibliothèque standard seule, échoue FERMÉ.

    python3 -I harness/mutation/verdict.py <outcomes.json de cargo-mutants> <seuil.txt> <durée en s>

Score = mutants tués (caught, et timeout : le test ne finit pas) / mutants jugés (tués + survivants).
Les mutants qui ne compilent pas (unviable) ne sont pas jugés. Vert (0) seulement si le rapport se
lit, que la passe de référence (baseline) est verte, qu'au moins un mutant est jugé, et que le score
atteint le seuil. Rouge (1) sinon.
"""
import json
import sys


def main(outcomes, seuil_txt, duree):
    try:
        o = json.load(open(outcomes, encoding="utf-8"))
        seuil = float([l for l in open(seuil_txt, encoding="utf-8") if l.strip() and not l.startswith("#")][0])
    except (OSError, ValueError, IndexError) as e:
        print("mutation : 🔴 rapport ou seuil illisible (%s)" % e)
        return 1
    base = [x for x in o.get("outcomes", []) if x.get("scenario") == "Baseline"]
    if not base or base[0].get("summary") != "Success":
        print("mutation : 🔴 passe de référence en échec : les tests ne sont pas verts sur le code intact")
        return 1
    tues = int(o.get("caught", 0)) + int(o.get("timeout", 0))
    survivants = int(o.get("missed", 0))
    juges = tues + survivants
    score = 100.0 * tues / juges if juges else 0.0
    ok = juges > 0 and score >= seuil
    print("mutation : %s %d mutants, %d tués (dont %d par délai), %d survivants, %d non compilables ; score %.1f %% (seuil %g %%) — harness/rapports/mutation/, %s s"
          % ("🟢" if ok else "🔴", int(o.get("total_mutants", 0)), tues, int(o.get("timeout", 0)), survivants,
             int(o.get("unviable", 0)), score, seuil, duree))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:4]) if len(sys.argv) == 4 else 2)
