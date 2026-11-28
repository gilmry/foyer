#!/usr/bin/env python3
"""Rend chaque deck de decks/*.md en une page HTML autonome dans <docs>/decks/.

Un deck est un fichier Markdown :

    ---
    titre: La boucle de rétroaction
    resume: La primitive dont tout hérite.
    sources: Boucle-de-retroaction.md, Methode-Foyer.md
    ---
    # Première diapo
    ...
    ---
    ## Deuxième diapo

L'en-tête (entre les deux premières lignes `---`) donne le titre, le résumé et
les fichiers sources ; chaque source doit exister, sinon le build échoue : un
deck ne cite pas un fichier disparu. Ensuite, une ligne qui vaut exactement
`---` sépare deux diapos (les lignes de tableau `|---|` ne coupent rien).

La page produite n'appelle aucun CDN : CSS et JS en ligne, navigation au
clavier (flèches, espace, Début, Fin), boutons précédent/suivant visibles
(dans une iframe, le clavier exige le focus), numéro de diapo dans l'URL
(#5), et une feuille d'impression qui met toutes les diapos à la suite.

Une dernière diapo, ajoutée d'office, cite les sources.

L'ordre des decks est celui des noms de fichier (préfixe NN-).
"""

from __future__ import annotations

import html
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "decks"
OUT = Path(os.environ.get("FOYER_DOCS_DIR", ROOT / ".build" / "docs")) / "decks"


def parse(path: Path) -> dict:
    lines = path.read_text(encoding="utf-8").splitlines()
    if not lines or lines[0].strip() != "---":
        raise SystemExit(f"{path}: l'en-tête doit commencer par ---")
    meta: dict[str, str] = {}
    i = 1
    while i < len(lines) and lines[i].strip() != "---":
        key, _, value = lines[i].partition(":")
        if key.strip():
            meta[key.strip()] = value.strip()
        i += 1
    if i == len(lines):
        raise SystemExit(f"{path}: en-tête non fermé")
    for key in ("titre", "resume", "sources"):
        if not meta.get(key):
            raise SystemExit(f"{path}: champ « {key} » manquant dans l'en-tête")
    sources = [s.strip() for s in meta["sources"].split(",") if s.strip()]
    missing = [s for s in sources if not (ROOT / s).exists()]
    if missing:
        raise SystemExit(f"{path}: sources introuvables : {', '.join(missing)}")

    slides: list[list[str]] = [[]]
    for line in lines[i + 1 :]:
        if line.strip() == "---":
            slides.append([])
        else:
            slides[-1].append(line)
    slides = [s for s in slides if "".join(s).strip()]
    if not slides:
        raise SystemExit(f"{path}: aucune diapo")
    return {
        "slug": path.stem,
        "titre": meta["titre"],
        "resume": meta["resume"],
        "sources": sources,
        "slides": ["\n".join(s) for s in slides],
    }


def all_decks() -> list[dict]:
    if not SRC.exists():
        return []
    return [parse(p) for p in sorted(SRC.glob("[0-9]*.md"))]


CSS = """
:root{--fond:#fffaf6;--texte:#1d1b1a;--doux:#6b625c;--accent:#e64a19;--carte:#fff;
--bord:rgba(0,0,0,.12);--code:#f3ece6}
@media (prefers-color-scheme:dark){:root{--fond:#1c1a19;--texte:#f1ece8;--doux:#b3a9a2;
--accent:#ff7043;--carte:#262321;--bord:rgba(255,255,255,.14);--code:#2f2b28}}
*{box-sizing:border-box}
html,body{margin:0;height:100%;background:var(--fond);color:var(--texte);
font:16px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{height:100%;display:flex;flex-direction:column}
.scene{flex:1;display:flex;align-items:center;justify-content:center;padding:2.2vmin 4vmin;
overflow:hidden}
.slide{display:none;width:100%;max-width:1100px;max-height:100%;overflow:auto;
font-size:clamp(14px,2.15vmin + 6px,26px)}
.slide.active{display:block}
.slide h1{font-size:2.1em;line-height:1.1;margin:0 0 .5em;color:var(--accent)}
.slide h2{font-size:1.45em;margin:0 0 .6em;color:var(--accent)}
.slide h3{font-size:1.1em;margin:.8em 0 .3em}
.slide p,.slide li{margin:.3em 0}
.slide ul,.slide ol{padding-left:1.3em;margin:.3em 0}
.slide blockquote{margin:.6em 0;padding:.4em .9em;border-left:4px solid var(--accent);
background:var(--carte);border-radius:0 8px 8px 0}
.slide code{background:var(--code);padding:.05em .3em;border-radius:4px;font-size:.88em}
.slide pre{background:var(--code);padding:.7em 1em;border-radius:8px;overflow:auto;
font-size:.8em;line-height:1.35}
.slide pre code{background:none;padding:0}
.slide table{border-collapse:collapse;font-size:.82em;margin:.5em 0;width:100%}
.slide th,.slide td{border:1px solid var(--bord);padding:.3em .55em;text-align:left;
vertical-align:top}
.slide th{background:var(--carte)}
.slide strong{color:var(--accent)}
.slide.titre{text-align:center}
.slide.titre p{color:var(--doux);font-size:1.15em}
nav{display:flex;align-items:center;gap:.6em;padding:.5em 1em;border-top:1px solid var(--bord);
font-size:14px;color:var(--doux)}
nav button{font:inherit;background:var(--carte);color:var(--texte);border:1px solid var(--bord);
border-radius:6px;padding:.3em .9em;cursor:pointer}
nav button:hover,nav button:focus-visible{border-color:var(--accent);outline:none}
nav .titre-deck{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.barre{height:3px;background:var(--accent);transition:width .2s}
@media print{
nav,.barre{display:none}
html,body,main{height:auto;background:#fff;color:#000}
.scene{display:block;padding:0}
.slide{display:block!important;max-height:none;overflow:visible;font-size:15pt;
page-break-after:always;padding:1.2cm}
}
"""

JS = """
(function(){
var s=[].slice.call(document.querySelectorAll('.slide'));
var n=document.getElementById('num'),b=document.getElementById('barre');
var i=0;
function go(k){i=Math.max(0,Math.min(s.length-1,k));
s.forEach(function(e,j){e.classList.toggle('active',j===i)});
n.textContent=(i+1)+' / '+s.length;b.style.width=((i+1)/s.length*100)+'%';
s[i].scrollTop=0;if(location.hash!=='#'+(i+1))history.replaceState(null,'','#'+(i+1));}
document.getElementById('prec').onclick=function(){go(i-1)};
document.getElementById('suiv').onclick=function(){go(i+1)};
document.addEventListener('keydown',function(e){
if(['ArrowRight','PageDown',' '].indexOf(e.key)>=0){e.preventDefault();go(i+1)}
else if(['ArrowLeft','PageUp'].indexOf(e.key)>=0){e.preventDefault();go(i-1)}
else if(e.key==='Home'){go(0)}else if(e.key==='End'){go(s.length-1)}});
var h=parseInt(location.hash.slice(1),10);go(isNaN(h)?0:h-1);
})();
"""


def render(deck: dict, md) -> str:
    parts = []
    for k, body in enumerate(deck["slides"]):
        md.reset()
        cls = "slide titre" if k == 0 else "slide"
        parts.append(
            f'<section class="{cls}" aria-label="Diapo {k + 1}">{md.convert(body)}</section>'
        )
    k = len(deck["slides"])
    items = "".join(f"<li><code>{html.escape(s)}</code></li>" for s in deck["sources"])
    parts.append(
        f'<section class="slide" aria-label="Diapo {k + 1}"><h2>Sources de ce deck</h2>'
        f"<p>Tout ce qui précède vient de ces fichiers du dépôt Foyer, qui font "
        f"autorité en cas d'écart :</p><ul>{items}</ul></section>"
    )
    sources = ", ".join(deck["sources"])
    titre = html.escape(deck["titre"])
    return (
        "<!doctype html>\n<html lang=\"fr\"><head><meta charset=\"utf-8\">"
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        f"<title>{titre} — Méthode Foyer</title>"
        f'<meta name="description" content="{html.escape(deck["resume"])}">'
        f"<!-- Sources : {html.escape(sources)} -->"
        f"<style>{CSS}</style></head><body><main>"
        f'<div class="scene">{"".join(parts)}</div>'
        '<div class="barre" id="barre"></div>'
        f'<nav><span class="titre-deck">{titre}</span>'
        '<button id="prec" aria-label="Diapo précédente">◀</button>'
        '<span id="num"></span>'
        '<button id="suiv" aria-label="Diapo suivante">▶</button></nav>'
        f"</main><script>{JS}</script></body></html>\n"
    )


def main() -> None:
    import markdown  # importé ici : gen_supports.py lit les en-têtes sans lui

    decks = all_decks()
    OUT.mkdir(parents=True, exist_ok=True)
    md = markdown.Markdown(extensions=["tables", "fenced_code", "sane_lists"])
    for deck in decks:
        (OUT / f"{deck['slug']}.html").write_text(render(deck, md), encoding="utf-8")
    print(f"Généré {len(decks)} deck(s) dans {OUT}")


if __name__ == "__main__":
    main()  # une erreur d'en-tête lève SystemExit(message) : code de sortie 1
