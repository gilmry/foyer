"""Adaptateurs de la veille : catalogues sources (réseau) et cache local (disque).

Un **catalogue source** est un objet qui sait dire sa version et rendre son contenu ; le domaine
ne voit que des listes de dictionnaires. Ajouter un catalogue = écrire une classe de plus ici, sur
le modèle de `CatalogueCWE` (voir README.md, « Ajouter un catalogue source »).

Aucune authentification : les deux sources MITRE se lisent sans clé (relevé du 2026-12-05).
- CWE : API REST `https://cwe-api.mitre.org/api/v1/` (`cwe/version`, `cwe/weakness/all`).
- CAPEC : l'API répond 403 ; le contenu se lit dans le fichier XML publié par MITRE
  (`https://capec.mitre.org/data/xml/capec_latest.xml`).
"""
from __future__ import annotations

import json
import os
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Protocol

AGENT = "foyer-veille-cwe/1 (+https://github.com/gilmry/foyer)"
DELAI = 120


class Catalogue(Protocol):
    nom: str

    def version(self) -> str: ...
    def contenu(self) -> bytes: ...


def lire_url(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": AGENT, "Accept": "application/json, application/xml"})
    with urllib.request.urlopen(req, timeout=DELAI) as r:  # noqa: S310 — URL fixe, https
        return r.read()


class CatalogueCWE:
    nom = "cwe"
    API = os.environ.get("FOYER_CWE_API", "https://cwe-api.mitre.org/api/v1").rstrip("/")

    def version(self) -> str:
        return json.loads(lire_url(f"{self.API}/cwe/version"))["ContentVersion"]

    def contenu(self) -> bytes:
        # ~10 Mo : une réponse tronquée a été constatée (2026-12-05). On n'accepte qu'un JSON
        # complet, sinon on retente ; rien de partiel n'entre dans le cache.
        derniere = None
        for _ in range(3):
            brut = lire_url(f"{self.API}/cwe/weakness/all")
            try:
                if json.loads(brut).get("Weaknesses"):
                    return brut
            except ValueError as e:
                derniere = e
        raise OSError(f"catalogue CWE incomplet après trois essais ({derniere})")


class CatalogueCAPEC:
    nom = "capec"
    XML = os.environ.get("FOYER_CAPEC_XML", "https://capec.mitre.org/data/xml/capec_latest.xml")

    def version(self) -> str:
        # La version est un attribut de la racine : le fichier entier est lu une fois, puis gardé
        # en cache sous ce nom de version (pas d'en-tête de version séparé publié par MITRE).
        self._xml = lire_url(self.XML)
        try:
            return analyser_xml(self._xml).get("Version", "inconnue")
        except ET.ParseError as e:  # réponse tronquée : rien n'entre dans le cache
            raise OSError(f"catalogue CAPEC illisible ({e})") from e

    def contenu(self) -> bytes:
        return getattr(self, "_xml", None) or lire_url(self.XML)


def analyser_xml(xml: bytes) -> ET.Element:
    """Bibliothèque standard seule (aucune dépendance) : le XML MITRE n'a pas de DOCTYPE, on refuse
    tout document qui en porte un. Sans DTD, ni entité externe ni expansion d'entités possible."""
    if b"<!DOCTYPE" in xml or b"<!ENTITY" in xml:
        raise ValueError("XML refusé : DOCTYPE ou ENTITY présent")
    return ET.fromstring(xml)


def faiblesses(json_cwe: bytes) -> list[dict]:
    return json.loads(json_cwe).get("Weaknesses", [])


def noms_capec(xml: bytes) -> dict[str, str]:
    """CAPEC-<n> → nom, depuis le XML publié (espace de noms ignoré)."""
    noms = {}
    for e in analyser_xml(xml).iter():
        if e.tag.rsplit("}", 1)[-1] == "Attack_Pattern" and e.get("ID"):
            noms[f"CAPEC-{e.get('ID')}"] = e.get("Name", "")
    return noms


class Cache:
    """`<racine>/<catalogue>/<version>.<ext>` et `<racine>/<catalogue>/courante` (nom de version).

    Hors du dépôt par défaut (`~/.cache/foyer/cwe`, ou FOYER_CWE_CACHE) : le contenu complet pèse
    une dizaine de mégaoctets par version. Seuls l'index réduit et le journal sont versionnés.
    """

    def __init__(self, racine: Path | None = None):
        self.racine = Path(racine or os.environ.get("FOYER_CWE_CACHE") or Path.home() / ".cache/foyer/cwe")

    def courante(self, catalogue: str) -> str:
        f = self.racine / catalogue / "courante"
        return f.read_text(encoding="utf-8").strip() if f.exists() else ""

    def lire(self, catalogue: str, version: str) -> bytes | None:
        for f in (self.racine / catalogue).glob(f"{version}.*"):
            return f.read_bytes()
        return None

    def ecrire(self, catalogue: str, version: str, ext: str, contenu: bytes) -> None:
        d = self.racine / catalogue
        d.mkdir(parents=True, exist_ok=True)
        tmp = d / f".{version}.{ext}.part"
        tmp.write_bytes(contenu)
        tmp.replace(d / f"{version}.{ext}")
        (d / "courante.part").write_text(version, encoding="utf-8")
        (d / "courante.part").replace(d / "courante")
