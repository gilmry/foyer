#!/usr/bin/env python3
"""Génère docs/supports.md (decks, simulateurs, pitchs) et docs/archives.md.

Les supports pédagogiques se font désormais en decks. Les médias générés
auparavant (vidéos, podcasts, infographies) sont rangés dans archives/ :
toujours publiés, sur une page Archives à part, mais plus produits.

Les decks viennent en tête : un index ordonné, puis chaque deck en iframe
(le HTML est produit par gen_decks.py, lancé avant ce script par le hook).

Idempotent : relancé à chaque build, la page reflète exactement l'état du
dossier — ajouter un média dans notebooklm/<catégorie>/ suffit à le publier,
sans rien éditer à la main.

Une section peut être éclatée en sous-sections (un titre par sous-dossier) :
c'est le cas des Podcasts, où « Deep Dive » et « Débat » sont distingués, le
Débat étant rejeté à la fin.

Les URL sont percent-encodées (UTF-8) pour servir correctement les noms
accentués sur GitHub Pages. Comme mkdocs.yml fixe use_directory_urls: false,
supports.html et notebooklm/ sont voisins à la racine du site : les liens
relatifs « notebooklm/... » résolvent correctement (y compris sous /foyer/) ;
de même pour archives.html et archives/.
"""

from pathlib import Path
import os
import sys
from urllib.parse import quote

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gen_decks import all_decks  # noqa: E402  (en-têtes des decks/*.md)

SRC = Path("notebooklm")
ARCHIVES = Path("archives")
DOCS_DIR = Path(os.environ.get("FOYER_DOCS_DIR", "docs"))
OUT = DOCS_DIR / "supports.md"
OUT_ARCHIVES = DOCS_DIR / "archives.md"

# Chaque entrée décrit une section. `split` éclate la section par sous-dossier ;
# `sub_labels` renomme l'affichage d'un sous-dossier ; `sub_last` force certains
# sous-dossiers en fin de section (ici, le Débat passe après le Deep Dive).
# Sections de la page Supports (dossier notebooklm/).
SECTIONS = [
    {
        "dir": "Simulateurs",
        "label": "🧮 Simulateurs interactifs",
        "desc": "Artefacts manipulables — se règlent directement dans la page, "
        "ou s'ouvrent en plein écran.",
    },
    {
        "dir": "Pitchs",
        "label": "📑 Pitchs (PDF)",
        "desc": "Supports de présentation, téléchargeables.",
    },
]

# Sections de la page Archives (dossier archives/).
ARCHIVE_SECTIONS = [
    {
        "dir": "Vidéos",
        "label": "🎬 Vidéos",
        "desc": "Présentations animées de la méthode.",
    },
    {
        "dir": "Podcasts",
        "label": "🎧 Podcasts",
        "desc": "Conversations audio générées.",
        "split": True,
        "sub_labels": {"Deep Dive": "Deep Dive", "Debat": "Débat"},
        "sub_last": ["Debat"],
    },
    {
        "dir": "Infographies",
        "label": "🖼️ Infographies",
        "desc": "Visuels de synthèse — cliquer pour agrandir.",
    },
]

MEDIA_EXTS = {".mp4", ".m4a", ".png", ".pdf", ".html"}
STYLE = 'style="width:100%;max-width:820px"'
# Les simulateurs occupent toute la largeur disponible (grilles 2 colonnes).
IFRAME_STYLE = (
    'style="width:100%;max-width:1100px;height:1500px;'
    'border:1px solid rgba(128,128,128,.25);border-radius:10px"'
)


def title_of(path: Path) -> str:
    return path.stem.replace("___", " — ").replace("_", " ").strip()


def url_of(path: Path) -> str:
    # chemin relatif à la racine du site (notebooklm/ y est copié tel quel)
    return quote(path.as_posix())


def render(path: Path, level: int = 3) -> str:
    suf = path.suffix.lower()
    url = url_of(path)
    title = title_of(path)
    h = "#" * level
    if suf == ".mp4":
        return (
            f"{h} {title}\n\n"
            f'<video controls preload="metadata" {STYLE}>\n'
            f'  <source src="{url}" type="video/mp4">\n'
            f'  <a href="{url}">Télécharger la vidéo</a>\n'
            f"</video>\n"
        )
    if suf == ".m4a":
        return (
            f"{h} {title}\n\n"
            f'<audio controls preload="metadata" {STYLE}>\n'
            f'  <source src="{url}" type="audio/mp4">\n'
            f'  <a href="{url}">Télécharger l\'audio</a>\n'
            f"</audio>\n"
        )
    if suf == ".png":
        return (
            f"{h} {title}\n\n"
            f'<a href="{url}" target="_blank" rel="noopener">'
            f'<img src="{url}" alt="{title}" {STYLE}></a>\n'
        )
    if suf == ".pdf":
        return f"- 📄 [{title}]({url}){{ target=_blank }} — *PDF*"
    if suf == ".html":
        return (
            f"{h} {title}\n\n"
            f"[Ouvrir en plein écran ↗]({url}){{ target=_blank rel=noopener }}\n\n"
            f'<iframe src="{url}" title="{title}" loading="lazy" {IFRAME_STYLE}>'
            f"</iframe>\n"
        )
    return f"- [{title}]({url})"


def media_in(folder: Path):
    return sorted(
        p for p in folder.rglob("*") if p.is_file() and p.suffix.lower() in MEDIA_EXTS
    )


def ordered_subdirs(folder: Path, sub_last):
    subs = sorted(p for p in folder.iterdir() if p.is_dir())
    last = [s for s in subs if s.name in sub_last]
    rest = [s for s in subs if s.name not in sub_last]
    # `rest` alphabétique, puis les sous-dossiers « rejetés en fin » dans l'ordre demandé.
    last.sort(key=lambda s: sub_last.index(s.name))
    return rest + last


DECK_IFRAME_STYLE = (
    'style="width:100%;max-width:1100px;aspect-ratio:16/10;'
    'border:1px solid rgba(128,128,128,.25);border-radius:10px"'
)


def decks_section() -> list[str]:
    """Les decks (decks/*.md, rendus par gen_decks.py dans decks/*.html)."""
    decks = all_decks()
    if not decks:
        return []
    lines = [
        "",
        "## 📽️ Decks — la méthode expliquée, diapo par diapo",
        "",
        "Chaque deck explique une partie du cadre, depuis ses fichiers sources "
        "(cités sur sa dernière diapo). Ils se lisent dans l'ordre, du "
        "principe au cycle de vie complet ; flèches du clavier ou boutons ◀ ▶ "
        "pour avancer, « plein écran » pour présenter, impression pour un PDF.",
        "",
        "| # | Deck | En une phrase |",
        "|---|---|---|",
    ]
    for k, d in enumerate(decks, 1):
        url = quote(f"decks/{d['slug']}.html")
        lines.append(
            f"| {k} | [{d['titre']}]({url}){{ target=_blank rel=noopener }} "
            f"| {d['resume']} |"
        )
    for d in decks:
        url = quote(f"decks/{d['slug']}.html")
        lines += [
            "",
            f"### {d['titre']}",
            "",
            f"{d['resume']} — [Ouvrir en plein écran ↗]({url})"
            "{ target=_blank rel=noopener }",
            "",
            f'<iframe src="{url}" title="{d["titre"]}" loading="lazy" '
            f"{DECK_IFRAME_STYLE}></iframe>",
        ]
    return lines


def emit_media(lines: list[str], src: Path, sections) -> bool:
    """Ajoute à `lines` les sections de médias trouvées sous `src`."""
    rendered_any = False
    seen = set()

    def emit_items(files, level):
        for f in files:
            lines.append("")
            lines.append(render(f, level))

    def emit_section(section):
        nonlocal rendered_any
        folder = src / section["dir"]
        if not folder.exists():
            return
        split = section.get("split", False)
        if not split:
            files = media_in(folder)
            if not files:
                return
            seen.add(folder.name)
            rendered_any = True
            lines.append("")
            lines.append(f"## {section['label']}")
            lines.append("")
            lines.append(section["desc"])
            emit_items(files, level=3)
            return

        # Section éclatée par sous-dossier.
        sub_labels = section.get("sub_labels", {})
        sub_last = section.get("sub_last", [])
        subdirs = [d for d in ordered_subdirs(folder, sub_last) if media_in(d)]
        direct = sorted(
            p
            for p in folder.iterdir()
            if p.is_file() and p.suffix.lower() in MEDIA_EXTS
        )
        if not subdirs and not direct:
            return
        seen.add(folder.name)
        rendered_any = True
        lines.append("")
        lines.append(f"## {section['label']}")
        lines.append("")
        lines.append(section["desc"])
        if direct:  # fichiers à la racine de la section (sans sous-dossier)
            emit_items(direct, level=3)
        for d in subdirs:
            lines.append("")
            lines.append(f"### {sub_labels.get(d.name, d.name)}")
            emit_items(media_in(d), level=4)

    if src.exists():
        for section in sections:
            emit_section(section)
        # Catégories non prévues : robustesse si un nouveau dossier apparaît.
        for folder in sorted(p for p in src.iterdir() if p.is_dir()):
            if folder.name not in seen:
                emit_section({"dir": folder.name, "label": folder.name, "desc": ""})
    return rendered_any


def write(out: Path, lines: list[str]) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"Généré {out}")


def main() -> None:
    lines = [
        "# Supports pédagogiques",
        "",
        "Ressources pour présenter et transmettre la Méthode Foyer. Les decks "
        "expliquent tout le cadre, diapo par diapo ; le simulateur se manipule "
        "directement dans la page ; les pitchs sont téléchargeables.",
        "",
        "Les anciens supports (vidéos, podcasts, infographies) sont rangés dans "
        "les [archives](archives.md) : ils restent consultables, mais on ne les "
        "produit plus.",
    ]
    deck_lines = decks_section()
    lines += deck_lines
    if not emit_media(lines, SRC, SECTIONS) and not deck_lines:
        lines += ["", "*Aucun support trouvé dans `decks/` ni dans `notebooklm/`.*"]
    write(OUT, lines)

    arch = [
        "# Archives des supports",
        "",
        "Supports générés avant le passage aux decks : vidéos, podcasts et "
        "infographies. Ils sont conservés tels quels et ne sont plus tenus à "
        "jour ; le cadre à jour se lit dans les [decks](supports.md).",
    ]
    if not emit_media(arch, ARCHIVES, ARCHIVE_SECTIONS):
        arch += ["", "*Aucun support archivé dans `archives/`.*"]
    write(OUT_ARCHIVES, arch)


if __name__ == "__main__":
    main()
