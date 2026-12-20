"""Connexion d'un compte du harnais, par les routes publiques, comme le ferait un navigateur.

  python3 -I harness/connexion.py jeton   <adresse> <identifiants.json>  → affiche un jeton porteur
  python3 -I harness/connexion.py session <adresse> <identifiants.json>  → affiche « Cookie: … »

`identifiants.json` : {"email": …, "password": …}, lu dans un fichier (jamais en argument). La
connexion ouvre une session (POST /api/auth/login, en-tête Origin de l'adresse) ; le jeton porteur
est demandé depuis cette session récente (POST /api/auth/token) : aucun jeton sur le seul mot de
passe (foyer#46). Bibliothèque standard seulement : tourne sur le poste comme dans la cible.
Sortie 1, sans rien afficher du secret, si une étape est refusée."""
from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.request
from urllib.parse import urlsplit


class Refus(Exception):
    pass


def _origine(adresse: str) -> str:
    """L'origine que le navigateur enverrait : celle de l'adresse, ou CONNEXION_ORIGINE quand on
    joint le service par une autre adresse que son adresse publique (depuis la cible elle-même)."""
    if os.environ.get("CONNEXION_ORIGINE"):
        return os.environ["CONNEXION_ORIGINE"].rstrip("/")
    parts = urlsplit(adresse)
    return f"{parts.scheme}://{parts.netloc}"


def poster(adresse: str, chemin: str, corps: dict | None, cookie: str | None = None) -> tuple[dict, list[str]]:
    """POST JSON ; rend (corps décodé, en-têtes Set-Cookie). Lève Refus sur un code ≠ 2xx."""
    entetes = {"Origin": _origine(adresse)}
    donnees = None
    if corps is not None:
        donnees = json.dumps(corps).encode("utf-8")
        entetes["Content-Type"] = "application/json"
    if cookie:
        entetes["Cookie"] = cookie
    requete = urllib.request.Request(adresse.rstrip("/") + chemin, donnees, entetes, method="POST")
    try:
        with urllib.request.urlopen(requete, timeout=20) as reponse:
            texte = reponse.read().decode("utf-8")
            poses = reponse.headers.get_all("Set-Cookie") or []
    except urllib.error.HTTPError as exc:
        raise Refus(f"{chemin} → {exc.code}") from None
    return (json.loads(texte) if texte else {}), poses


def _cookie(poses: list[str]) -> str:
    """Le premier cookie posé avec une valeur (nom=valeur), sans ses attributs."""
    for pose in poses:
        paire = pose.split(";", 1)[0].strip()
        if "=" in paire and paire.split("=", 1)[1].strip('"'):
            return paire
    raise Refus("aucun cookie de session posé")


def session(adresse: str, identifiants: dict) -> str:
    _, poses = poster(adresse, "/api/auth/login", identifiants)
    return _cookie(poses)


def jeton(adresse: str, identifiants: dict) -> str:
    corps, _ = poster(adresse, "/api/auth/token", None, session(adresse, identifiants))
    return corps["token"]


def main(argv: list[str]) -> int:
    if len(argv) != 4 or argv[1] not in ("jeton", "session"):
        sys.stderr.write("usage : connexion.py jeton|session <adresse> <identifiants.json>\n")
        return 2
    with open(argv[3], encoding="utf-8") as f:
        identifiants = json.load(f)
    try:
        sortie = jeton(argv[2], identifiants) if argv[1] == "jeton" else "Cookie: " + session(argv[2], identifiants)
    except (Refus, OSError, KeyError, ValueError) as exc:
        sys.stderr.write(f"connexion refusée : {type(exc).__name__} {exc}\n")
        return 1
    print(sortie)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
