"""Gate `sast` : le verdict (harness/sast_verdict.py) échoue fermé. Fonctions pures, éprouvées sur
des SARIF et des fichiers de règles faits à la main ; le passage réel d'Opengrep est rejoué par
harness/sast-autotest.sh."""
from __future__ import annotations

from pathlib import Path

from harness import sast_verdict as v

RACINE = Path(__file__).resolve().parents[2]


def _sarif(regles: set[str], constats: list[tuple[str, str]] = ()) -> dict:
    return {"runs": [{
        "tool": {"driver": {"rules": [{"id": "regles." + r} for r in sorted(regles)]}},
        "invocations": [{"executionSuccessful": True, "toolExecutionNotifications": []}],
        "results": [{"ruleId": "regles." + r, "locations": [{"physicalLocation": {
            "artifactLocation": {"uri": f}, "region": {"startLine": 1}}}]} for r, f in constats],
    }]}


def test_les_regles_du_kit_sont_lues_dans_le_texte_des_fichiers() -> None:  # @happy
    toutes, sans = v.regles_declarees(RACINE / "harness" / "sast")
    assert {"sql-construit-par-interpolation", "fetch-hors-transport"} <= toutes
    assert sans == {"svelte-html-brut", "dom-html-brut", "iframe-sans-sandbox"}


def test_chaque_regle_a_son_dossier_de_temoins() -> None:  # @happy
    toutes, _ = v.regles_declarees(RACINE / "harness" / "sast")
    temoins = {p.name for p in (RACINE / "harness" / "sast" / "temoins").iterdir() if p.is_dir()}
    assert temoins == set(toutes)


def test_un_constat_accepte_avec_sa_raison_est_vert() -> None:  # @happy
    sarif = _sarif({"r"}, [("r", "app/x.py")])
    assert v.juger_produit(sarif, "r app/x.py 1\n", "| `r` | `app/x.py` | raison |", {"r"}) == []


def test_un_constat_hors_du_tri_rougit() -> None:  # @negative
    erreurs = v.juger_produit(_sarif({"r"}, [("r", "app/x.py")]), "", "", {"r"})
    assert erreurs == ["r app/x.py : 1 constat(s), 0 accepté(s)"]


def test_une_regle_sans_exception_refuse_le_tri() -> None:  # @negative
    erreurs = v.juger_produit(_sarif({"s"}, [("s", "f.svelte")]), "s f.svelte 1\n", "s f.svelte", {"s"}, {"s"})
    assert "acceptes.txt:1 : s est sans exception, aucune ligne au tri" in erreurs
    assert "s f.svelte : 1 constat(s), règle sans exception" in erreurs


def test_un_tri_perime_ou_sans_raison_rougit() -> None:  # @edge
    erreurs = v.juger_produit(_sarif({"r"}), "r app/x.py 2\n", "", {"r"})
    assert any("tri périmé" in e for e in erreurs)
    assert any("sans raison dans TRIAGE.md" in e for e in erreurs)


def test_une_regle_declaree_non_chargee_rougit() -> None:  # @edge
    erreurs = v.juger_produit(_sarif({"r"}), "", "", {"r", "cassee"})
    assert erreurs == ["règle attendue non chargée : cassee"]


def test_un_fichier_du_produit_non_analyse_rougit() -> None:  # @edge
    erreurs = v.juger_produit(_sarif({"r"}), "", "", {"r"}, analyses={"app/a.py"},
                              inventaire_reel={"app/a.py", "app/b.min.js"})
    assert erreurs == ["fichier du produit non analysé : app/b.min.js"]


def test_un_rapport_vide_ou_une_erreur_d_opengrep_rougit() -> None:  # @edge
    assert v.juger_produit({}, "", "", set()) == ["aucun passage d'Opengrep dans le rapport"]
    assert "Opengrep a rendu le code 2" in v.juger_produit(_sarif(set()), "", "", set(), code=2)


def test_une_regle_ecartee_sans_code_de_sortie_rougit_par_le_sarif() -> None:  # @edge
    """Opengrep peut sauter une règle illisible en rendant 0 : seul le SARIF le dit, dans les
    notifications du passage. Le verdict rougit, même si la liste des règles chargées est complète."""
    sarif = _sarif({"r"})
    sarif["runs"][0]["invocations"][0]["toolExecutionNotifications"] = [{
        "level": "error", "descriptor": {"id": "Rule parse error"},
        "message": {"text": "Rule parse error in rule regles.r:\nInvalid pattern"}}]
    erreurs = v.juger_produit(sarif, "", "", {"r"}, code=0)
    assert erreurs == ["Opengrep signale « Rule parse error » : Rule parse error in rule regles.r:"]
    sarif["runs"][0]["invocations"][0]["toolExecutionNotifications"][0].pop("level")
    assert v.juger_produit(sarif, "", "", {"r"}, code=0) == erreurs  # sans niveau : une erreur


def test_l_inventaire_refuse_extension_inconnue_et_fichier_d_exclusion(tmp_path) -> None:  # @negative
    (tmp_path / "app").mkdir()
    (tmp_path / "app" / "a.py").write_text("")
    (tmp_path / "app" / "b.rb").write_text("")
    (tmp_path / "app" / ".semgrepignore").write_text("")
    fichiers, erreurs = v.inventaire(tmp_path, ["app", "front"])
    assert fichiers == {"app/a.py"}
    assert sorted(erreurs) == ["dossier du produit absent : front",
                               "extension inconnue du gate (ni analysée, ni inerte) : app/b.rb",
                               "fichier d'exclusion refusé (exception locale) : app/.semgrepignore"]
