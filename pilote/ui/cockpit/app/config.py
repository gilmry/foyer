"""Configuration locale du cockpit : les produits suivis, leurs sources déclarées, leurs astreintes.

Fichier `produits.json`, propre au poste, ignoré par git (voir produits.example.json). Il ne porte
aucun secret : le secret d'une source (signature de ses webhooks) vit dans l'environnement du
cockpit, sous le nom SIGNAL_<PRODUIT>_<SOURCE>, injecté par SOPS au lancement.

Règle 1 de pilote/signaux.md : le type d'un signal vient de la source déclarée. Une source déclare
la liste fermée des types qu'elle émet ; un type de rang « — » (ouvert par un humain seulement) ne
peut pas être déclaré par une source : la configuration est refusée.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path

from routage import NOM, Route

PRODUIT = re.compile(r"^[a-z0-9][a-z0-9-]{0,30}$")
PERSONNE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
IMAGES_AGENT = {"atelier-kit-actix-agent:local"}   # l'image d'agent du kit, construite par son atelier
HARNAIS = {"claude", "opencode", "shell"}


class ConfigRefusee(ValueError):
    pass


@dataclass(frozen=True)
class Source:
    nom: str
    types: tuple[str, ...]
    releve: str | None = None          # URL d'une sonde que le cockpit relève lui-même

    def variable_secret(self, produit: str) -> str:
        return f"SIGNAL_{produit}_{self.nom}".upper().replace("-", "_")


@dataclass(frozen=True)
class Produit:
    nom: str
    depot: str
    image: str
    harnais: str
    po: str
    astreintes: dict[str, str]
    sources: dict[str, Source]

    def repond(self, personas: tuple[str, ...]) -> str:
        """Qui répond de l'instance : la personne de garde du premier persona, sinon le PO."""
        for p in personas:
            garde = self.astreintes.get(p.rsplit("/", 1)[-1])
            if garde:
                return garde
        return self.po


def charger(chemin: Path, routes: dict[str, Route]) -> dict[str, Produit]:
    try:
        brut = json.loads(chemin.read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        raise ConfigRefusee(f"{chemin} illisible : {e}") from e
    produits: dict[str, Produit] = {}
    for p in brut.get("produits", []):
        nom = p.get("nom", "")
        if not PRODUIT.match(nom) or nom in produits:
            raise ConfigRefusee(f"nom de produit refusé : {nom!r}")
        depot = p.get("depot", "")
        if not depot.startswith("/") or depot.startswith("/mnt/") or ".." in depot:
            raise ConfigRefusee(f"{nom} : dépôt absolu exigé, jamais sous /mnt ({depot!r})")
        image = p.get("image", "")
        if image not in IMAGES_AGENT:
            raise ConfigRefusee(f"{nom} : image d'agent hors liste ({image!r})")
        harnais = p.get("harnais", "claude")
        if harnais not in HARNAIS:
            raise ConfigRefusee(f"{nom} : harnais inconnu ({harnais!r})")
        po = p.get("po", "")
        if not PERSONNE.match(po):
            raise ConfigRefusee(f"{nom} : PO absent ou mal formé")
        astreintes = p.get("astreintes", {})
        for persona, personne in astreintes.items():
            if not NOM.match(persona) or not PERSONNE.match(personne):
                raise ConfigRefusee(f"{nom} : astreinte mal formée ({persona!r})")
        sources: dict[str, Source] = {}
        for s in p.get("sources", []):
            snom = s.get("nom", "")
            if not NOM.match(snom) or snom in sources:
                raise ConfigRefusee(f"{nom} : nom de source refusé ({snom!r})")
            types = tuple(s.get("types", []))
            if not types:
                raise ConfigRefusee(f"{nom}/{snom} : aucun type déclaré")
            for t in types:
                r = routes.get(t)
                if r is None:
                    raise ConfigRefusee(f"{nom}/{snom} : type absent de signaux.md ({t!r})")
                if not r.automatique:
                    raise ConfigRefusee(f"{nom}/{snom} : « {t} » ne s'ouvre que par un humain")
            releve = s.get("releve")
            if releve is not None:
                if not re.fullmatch(r"https?://[A-Za-z0-9.:/_-]{1,200}", releve) or types != ("sonde-rouge",):
                    raise ConfigRefusee(f"{nom}/{snom} : une relève est une URL de sonde, de type sonde-rouge")
            sources[snom] = Source(snom, types, releve)
        produits[nom] = Produit(nom, depot, image, harnais, po, dict(astreintes), sources)
    if not produits:
        raise ConfigRefusee("aucun produit déclaré")
    return produits
