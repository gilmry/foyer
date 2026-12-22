"""Connexion d'un compte du harnais, par les routes publiques, comme le ferait un navigateur.

  python3 -I harness/connexion.py jeton   <adresse> <identifiants.json>  → affiche un jeton porteur
  python3 -I harness/connexion.py session <adresse> <identifiants.json>  → affiche « Cookie: … »
  python3 -I harness/connexion.py code    <identifiants.json>            → affiche le code TOTP suivant

`identifiants.json` : {"email": …, "password": …}, lu dans un fichier (jamais en argument). La
connexion se fait en deux temps (ADR-003) : mot de passe (POST /api/login, en-tête Origin de
l'adresse), puis, selon l'étape rendue :
  - `enrolement` : le second facteur est enrôlé (secret tiré par le serveur), confirmé par son
    premier code ; le secret (`totp`), les codes de récupération et le dernier pas accepté sont
    écrits À CÔTÉ des identifiants, dans `<identifiants.json>.2fa` (droits 600), pour les
    connexions suivantes ; le fichier d'identifiants reste tel quel (il sert aussi de corps) ;
  - `mfa` : le code est calculé depuis `totp` de ce fichier (pour un compte déjà enrôlé ailleurs,
    le porteur l'y écrit : {"totp": "<clé en base 32>"}). Chaque pas de 30 s ne sert qu'une fois (rejeu refusé) : le harnais prend
    le pas suivant le dernier accepté, et attend qu'il entre dans la fenêtre s'il le faut.
Le jeton porteur est demandé depuis la session complète ainsi ouverte (POST /api/tokens) :
aucun jeton sur le seul mot de passe (foyer#46). Bibliothèque standard seulement : tourne sur le
poste comme dans la cible. Sortie 1, sans rien afficher du secret, si une étape est refusée."""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import socket
import ssl
import struct
import sys
import time
import urllib.error
import urllib.request
from urllib.parse import urlsplit

PAS = 30

# Un nom en `.localhost` se résout sur la boucle locale, comme le font curl et les navigateurs
# (RFC 6761) ; CONNEXION_CA : autorité de test reconnue en plus (gate `k8s`). Comme kit-actix et
# kit-fastapi.
_resoudre = socket.getaddrinfo


def _boucle_locale(hote, *args, **kwargs):
    if isinstance(hote, str) and hote.endswith(".localhost"):
        hote = "127.0.0.1"
    return _resoudre(hote, *args, **kwargs)


socket.getaddrinfo = _boucle_locale
_CONTEXTE = ssl.create_default_context()
if os.environ.get("CONNEXION_CA"):
    _CONTEXTE.load_verify_locations(os.environ["CONNEXION_CA"])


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
        with urllib.request.urlopen(requete, timeout=20, context=_CONTEXTE) as reponse:
            texte = reponse.read().decode("utf-8")
            poses = reponse.headers.get_all("Set-Cookie") or []
    except urllib.error.HTTPError as exc:
        raise Refus(f"{chemin} → {exc.code}") from None
    return (json.loads(texte) if texte else {}), poses


PREAUTH = "kit_preauth"


def _cookie(poses: list[str], partielle: bool = False) -> str:
    """Le premier cookie posé avec une valeur (nom=valeur), sans ses attributs ; un cookie effacé
    (valeur vide, ou « deleted » à date passée) ne compte pas."""
    for pose in poses:
        paire = pose.split(";", 1)[0].strip()
        if "=" in paire and paire.split("=", 1)[1].strip('"') not in ("", "deleted") \
                and (paire.split("=", 1)[0] == PREAUTH) == partielle:
            return paire
    raise Refus("aucun cookie de session posé")


def code_totp(secret_b32: str, pas: int) -> str:
    """RFC 6238 : HMAC-SHA-1, 6 chiffres (le même calcul que le domaine, ici sans dépendance)."""
    cle = base64.b32decode(secret_b32 + "=" * (-len(secret_b32) % 8))
    mac = hmac.new(cle, struct.pack(">Q", pas), hashlib.sha1).digest()
    decalage = mac[-1] & 0x0F
    return f"{(struct.unpack('>I', mac[decalage:decalage + 4])[0] & 0x7FFFFFFF) % 10**6:06d}"


def _code_suivant(identifiants: dict) -> str:
    """Le code du premier pas jamais accepté, dans la fenêtre de ±1 pas du serveur."""
    dernier = identifiants.get("dernier_pas")
    while True:
        courant = int(time.time()) // PAS
        voulu = courant if dernier is None else max(courant - 1, dernier + 1)
        if voulu <= courant + 1:
            identifiants["dernier_pas"] = voulu
            return code_totp(identifiants["totp"], voulu)
        time.sleep(PAS - time.time() % PAS + 0.5)


def session(adresse: str, identifiants: dict) -> str:
    """Ouvre une session complète ; `identifiants` reçoit ce qu'il faut garder (secret, pas)."""
    corps, poses = poster(adresse, "/api/login", {"email": identifiants["email"],
                                                       "password": identifiants["password"]})
    etape = corps.get("step", "complete")
    if etape == "complete":
        return _cookie(poses)
    partielle = _cookie(poses, partielle=True)
    if etape == "enrolement":
        enrolement, _ = poster(adresse, "/api/auth/second-factor/enrolment", None, partielle)
        identifiants["totp"], identifiants["dernier_pas"] = enrolement["secret"], None
        codes, poses = poster(adresse, "/api/auth/second-factor/enrolment/confirm",
                              {"code": _code_suivant(identifiants)}, partielle)
        identifiants["recuperation"] = codes["recoveryCodes"]
        return _cookie(poses)
    if etape == "mfa":
        if not identifiants.get("totp"):
            raise Refus("second facteur attendu, aucune clé TOTP dans les identifiants")
        _, poses = poster(adresse, "/api/auth/second-factor/verify", {"code": _code_suivant(identifiants)}, partielle)
        return _cookie(poses)
    raise Refus(f"étape inconnue : {etape}")


def jeton(adresse: str, identifiants: dict) -> str:
    corps, _ = poster(adresse, "/api/tokens", None, session(adresse, identifiants))
    return corps["token"]


def main(argv: list[str]) -> int:
    if argv[1:2] == ["code"] and len(argv) == 3:
        argv = [argv[0], "code", "", argv[2]]
    if len(argv) != 4 or argv[1] not in ("jeton", "session", "code"):
        sys.stderr.write("usage : connexion.py jeton|session <adresse> <identifiants.json> | code <identifiants.json>\n")
        return 2
    with open(argv[3], encoding="utf-8") as f:
        identifiants = json.load(f)
    etat = argv[3] + ".2fa"
    if os.path.exists(etat):
        with open(etat, encoding="utf-8") as f:
            identifiants.update(json.load(f))
    try:
        if argv[1] == "code":
            sortie = _code_suivant(identifiants)
        elif argv[1] == "jeton":
            sortie = jeton(argv[2], identifiants)
        else:
            sortie = "Cookie: " + session(argv[2], identifiants)
    except (Refus, OSError, KeyError, ValueError) as exc:
        sys.stderr.write(f"connexion refusée : {type(exc).__name__} {exc}\n")
        return 1
    finally:
        # Le secret et le dernier pas restent pour la connexion suivante (fichier à droits restreints).
        garde = {k: identifiants[k] for k in ("totp", "dernier_pas", "recuperation") if k in identifiants}
        if garde:
            descripteur = os.open(etat, os.O_WRONLY | os.O_TRUNC | os.O_CREAT, 0o600)
            with os.fdopen(descripteur, "w", encoding="utf-8") as f:
                json.dump(garde, f)
    print(sortie)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
