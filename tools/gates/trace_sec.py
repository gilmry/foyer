#!/usr/bin/env python3
"""Gate `trace-sec` : chaque exigence SEC-xxx du modèle de menaces est citée par un test.

Le pourquoi vit dans `skills/cycle-dev.md` (« Tracer SEC-xxx jusqu'au test »). Stdlib, hors réseau.
Un projet vit à côté de Foyer : il **copie** ce fichier dans son `harness/` et l'appelle de là.

    python3 trace_sec.py --exigences docs/conception/04-architecture.md --tests tests
        [--tests features …] [--exige SEC-001,SEC-018] [--complet]
        [--hors-test docs/conception/sec-hors-test.md] [--json rapports/trace-sec.json]

Sortie 0 = vert. Rouge si : un test cite une exigence inconnue ; une exigence de `--exige` (celles de
la story en cours) n'a aucun test ; avec `--complet` (avant promotion), une exigence déclarée n'a ni
test ni ligne motivée dans le fichier `--hors-test` (revue AppSec, pentest, risque accepté par ADR).
Une citation est un renvoi, pas une preuve : que le test rougisse quand on viole l'exigence reste
l'affaire du gardien `@security` au bleu.
"""
import argparse, json, os, re, sys

SEC = re.compile(r"(?<![\w-])SEC-(?:K\d{2,}|\d{3,})\b")  # pas `NFR-SEC-012` ; `SEC-Kxx` : exigences d'un kit
EXT = (".py", ".feature", ".rs", ".ts", ".tsx", ".js", ".php", ".java", ".kt", ".cs", ".go", ".sh", ".robot")
IGNORES = {".git", "node_modules", "target", "vendor", "__pycache__", ".venv", "dist", "build"}


def declarees(fichiers):
    trouvees = set()
    for f in fichiers:
        with open(f, encoding="utf-8") as h:
            trouvees |= set(SEC.findall(h.read()))
    return trouvees


def citations(racines):
    cites = {}
    for racine in racines:
        if not os.path.exists(racine):
            raise SystemExit(f"trace-sec 🔴 dossier de tests introuvable : {racine}")
        chemins = [racine] if os.path.isfile(racine) else [
            os.path.join(d, n) for d, sous, noms in os.walk(racine)
            if not sous.__setitem__(slice(None), [s for s in sous if s not in IGNORES])
            for n in noms if n.endswith(EXT)]
        for chemin in sorted(chemins):
            with open(chemin, encoding="utf-8", errors="replace") as h:
                for no, ligne in enumerate(h, 1):
                    for ident in SEC.findall(ligne):
                        cites.setdefault(ident, []).append(f"{chemin}:{no}")
    return cites


def hors_test(fichier):
    """SEC-xxx → raison. Une ligne sans raison écrite (moins de 10 caractères) ne dispense de rien."""
    motifs = {}
    if fichier:
        with open(fichier, encoding="utf-8") as h:
            for ligne in h:
                for ident in SEC.findall(ligne):
                    raison = SEC.sub("", ligne).strip(" \t\n|:·-—*`")
                    if len(raison) >= 10:
                        motifs[ident] = raison
    return motifs


def juger(decl, cites, exige=(), complet=False, motifs=None):
    motifs = motifs or {}
    inconnues = sorted(set(cites) - decl)
    exigees_nues = sorted(e for e in exige if e not in cites)
    nues = sorted(decl - set(cites) - set(motifs))
    erreurs = [f"{i} citée par un test mais absente des exigences ({cites[i][0]})" for i in inconnues]
    erreurs += [f"{e} exigée par la story et sans test" for e in exigees_nues]
    if complet:
        erreurs += [f"{n} sans test ni motif écrit" for n in nues if n not in exigees_nues]
    return {"declarees": len(decl), "couvertes": len(decl & set(cites)), "hors_test": sorted(set(motifs) & decl),
            "sans_test": nues, "inconnues": inconnues, "erreurs": erreurs,
            "matrice": {i: cites.get(i, []) for i in sorted(decl)}}


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--exigences", action="append", required=True)
    p.add_argument("--tests", action="append", required=True)
    p.add_argument("--exige", default="")
    p.add_argument("--complet", action="store_true")
    p.add_argument("--hors-test")
    p.add_argument("--json")
    a = p.parse_args(argv)
    decl = declarees(a.exigences)
    if not decl:
        print("trace-sec 🔴 aucune exigence SEC-xxx dans", ", ".join(a.exigences))
        return 1
    r = juger(decl, citations(a.tests), [e for e in a.exige.split(",") if e], a.complet, hors_test(a.hors_test))
    if a.json:
        os.makedirs(os.path.dirname(a.json) or ".", exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as h:
            json.dump(r, h, ensure_ascii=False, indent=2)
    print(f"trace-sec : {r['couvertes']}/{r['declarees']} exigences citées par un test, "
          f"{len(r['hors_test'])} hors test motivées, {len(r['sans_test'])} à couvrir")
    if r["sans_test"]:
        print("  à couvrir :", " ".join(r["sans_test"]))
    for e in r["erreurs"]:
        print("  🔴", e)
    print("trace-sec", "🔴" if r["erreurs"] else "🟢")
    return 1 if r["erreurs"] else 0


if __name__ == "__main__":
    sys.exit(main())
