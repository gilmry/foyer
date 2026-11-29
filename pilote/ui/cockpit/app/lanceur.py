"""Lanceur d'instances du cockpit : la seule pièce qui agit (ADR-007 de kit-actix, point 5).

Il ne crée aucun conteneur. Chaque produit a son conteneur d'agent, déclaré d'avance dans la
composition (`cockpit-agent-<produit>`, généré par generer.py) et laissé arrêté. Le lanceur ne sait
que le démarrer et l'arrêter, par un proxy de socket qui refuse tout le reste (création, exec,
images, volumes) : même compromis, il ne peut pas monter le socket dans un conteneur neuf.

Il ne croit pas l'API sur parole : il reçoit le produit, la source, le type et une référence, et
refait lui-même le routage depuis pilote/signaux.md et produits.json. L'ordre qu'il écrit
(`/etat/ordres/<produit>/ordre.json`, monté en lecture seule dans l'agent) ne contient que des
valeurs de forme fermée : jamais le texte d'un signal.
"""
from __future__ import annotations

import http.client
import json
import os
import re
import sys
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from config import charger  # noqa: E402
from routage import lire_table  # noqa: E402

FOYER = Path(os.environ.get("FOYER_DEPOT", "/foyer"))
ETAT = Path(os.environ.get("COCKPIT_ETAT", "/etat"))
ROUTES = lire_table(FOYER)
PRODUITS = charger(Path(os.environ.get("COCKPIT_PRODUITS", "/config/produits.json")), ROUTES)
REFERENCE = re.compile(r"^[A-Za-z0-9#._:-]{1,64}$")


def docker(hote: str, methode: str, chemin: str) -> tuple[int, dict]:
    c = http.client.HTTPConnection(hote, 2375, timeout=15)
    try:
        c.request(methode, chemin)
        r = c.getresponse()
        corps = r.read()
        try:
            return r.status, json.loads(corps or b"{}")
        except ValueError:
            return r.status, {}
    finally:
        c.close()


def conteneur(produit: str) -> str:
    return f"cockpit-agent-{produit}"


def etat(produit: str) -> dict:
    code, info = docker("socket-lecture", "GET", f"/containers/{conteneur(produit)}/json")
    if code != 200:
        return {"present": False, "en_marche": False}
    s = info.get("State", {})
    return {"present": True, "en_marche": bool(s.get("Running")),
            "depuis": s.get("StartedAt"), "fin": s.get("FinishedAt")}


def ordre(corps: dict) -> dict:
    nom = corps.get("produit")
    produit = PRODUITS.get(nom) if isinstance(nom, str) else None
    if produit is None:
        raise PermissionError("produit inconnu")
    source = produit.sources.get(corps.get("source", ""))
    type_ = corps.get("type")
    if source is None or type_ not in source.types:
        raise PermissionError("source ou type non déclarés pour ce produit")
    route = ROUTES[type_]
    if not route.automatique:
        raise PermissionError("ligne ouverte par un humain seulement")
    ref = corps.get("reference", "")
    return {
        "produit": produit.nom, "type": type_, "source": source.nom,
        "reference": ref if isinstance(ref, str) and REFERENCE.match(ref) else "sans-reference",
        "porte": route.porte, "phase": route.phase, "personas": list(route.personas),
        "skills": list(route.skills), "role": route.role, "rang": route.rang,
        "pour": produit.repond(route.personas), "harnais": produit.harnais,
        "quand": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }


def ecrire_ordre(o: dict) -> None:
    dossier = ETAT / "ordres" / o["produit"]
    dossier.mkdir(parents=True, exist_ok=True)
    tmp = dossier / "ordre.json.tmp"
    tmp.write_text(json.dumps(o, ensure_ascii=False), encoding="utf-8")
    tmp.replace(dossier / "ordre.json")


class Lanceur(BaseHTTPRequestHandler):
    def _repondre(self, code: int, corps: dict) -> None:
        brut = json.dumps(corps, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(brut)))
        self.end_headers()
        self.wfile.write(brut)

    def log_message(self, *_):   # aucun corps de requête dans les journaux
        pass

    def do_GET(self):
        if self.path != "/etat":
            return self._repondre(404, {"erreur": "inconnu"})
        self._repondre(200, {n: etat(n) for n in PRODUITS})

    def do_POST(self):
        longueur = int(self.headers.get("Content-Length") or 0)
        if longueur > 2048:
            return self._repondre(413, {"erreur": "trop long"})
        try:
            corps = json.loads(self.rfile.read(longueur) or b"{}")
            if not isinstance(corps, dict):
                raise ValueError
        except ValueError:
            return self._repondre(400, {"erreur": "JSON attendu"})
        if self.path == "/lancer":
            try:
                o = ordre(corps)
            except PermissionError as e:
                return self._repondre(403, {"erreur": str(e)})
            e = etat(o["produit"])
            if not e["present"]:
                return self._repondre(503, {"erreur": "conteneur d'agent absent (lancer.sh)"})
            if e["en_marche"]:
                return self._repondre(409, {"erreur": "une instance tourne déjà pour ce produit"})
            ecrire_ordre(o)
            code, _ = docker("socket-lanceur", "POST", f"/containers/{conteneur(o['produit'])}/start")
            if code not in (204, 304):
                return self._repondre(502, {"erreur": f"démarrage refusé ({code})"})
            return self._repondre(201, o)
        if self.path == "/arreter":
            nom = corps.get("produit")
            if nom not in PRODUITS:
                return self._repondre(403, {"erreur": "produit inconnu"})
            code, _ = docker("socket-lanceur", "POST", f"/containers/{conteneur(nom)}/stop?t=5")
            return self._repondre(200 if code in (204, 304) else 502, {"produit": nom, "arret": code})
        self._repondre(404, {"erreur": "inconnu"})


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8090), Lanceur).serve_forever()
