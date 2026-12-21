"""Verdict du gate `fuzz` (harness/run-fuzz.sh) : bibliothèque standard seule, échoue FERMÉ.

    python3 -I harness/fuzz/verdict.py <dossier des rapports> <durée en s> <persistance>…

Un sous-dossier par persistance jouée : JUnit de Schemathesis, `sortie.txt`, `code`, `cible.txt`
(journal du serveur). Vert (0) seulement si chaque persistance attendue a un passage, au moins un
cas, aucun cas en échec, un code de sortie nul, des réponses lues au journal du serveur (une ligne
d'accès par réponse, lue par `harness/dast_verdict.py`, commun aux trois kits : échec fermé), aucune
réponse 5xx ni panique. Rouge (1) sinon.
"""
import glob
import os
import re
import sys
import xml.etree.ElementTree as ET

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import dast_verdict  # noqa: E402  (harness/dast_verdict.py)


def lire(chemin):
    try:
        return open(chemin, encoding="utf-8", errors="replace").read()
    except OSError:
        return ""


def main(sortie, duree, attendus):
    lignes, rouge, vus = [], False, set()
    for d in sorted(glob.glob(os.path.join(sortie, "*", ""))):
        nom = os.path.basename(os.path.dirname(d))
        vus.add(nom)
        cas = echecs = 0
        for x in glob.glob(os.path.join(d, "*.xml")):
            try:
                racine = ET.parse(x).getroot()
            except ET.ParseError:
                rouge = True
                continue
            for tc in racine.iter("testcase"):
                cas += 1
                echecs += 1 if (tc.findall("failure") or tc.findall("error")) else 0
        code = lire(os.path.join(d, "code")).strip() or "?"
        journal = lire(os.path.join(d, "cible.txt"))
        statuts = dast_verdict.codes(journal)
        erreurs = statuts.get("5", 0)
        paniques = journal.count("panicked at")
        m = re.search(r"Test cases:\s*\n\s*(.+)", lire(os.path.join(d, "sortie.txt")))
        rouge = rouge or cas == 0 or echecs > 0 or code != "0" or not statuts or erreurs > 0 or paniques > 0
        lignes.append("%s : %d opération(s), %d en échec, code %s, %d réponse(s) lue(s) au journal, %d réponse(s) 5xx, %d panique(s)%s"
                      % (nom, cas, echecs, code, sum(statuts.values()), erreurs, paniques, (" (" + m.group(1).strip() + ")") if m else ""))
    manquants = [p for p in attendus if p not in vus]
    rouge = rouge or bool(manquants) or not lignes
    for p in manquants:
        print("  ✗ %s : aucun passage" % p)
    print("fuzz : %s %s — harness/rapports/%s/, %s s" % ("🔴" if rouge else "🟢", " ; ".join(lignes) or "aucun passage", os.path.basename(sortie.rstrip("/")), duree))
    return 1 if rouge else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2], sys.argv[3:]) if len(sys.argv) >= 4 else 2)
