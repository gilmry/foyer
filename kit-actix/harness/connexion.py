"""Connexion d'un compte du harnais, par les routes publiques, comme le ferait un navigateur
(repris de kit-fastapi, ADR-009 ; ici avec la double soumission anti-falsification d'actix).

  python3 -I harness/connexion.py session <adresse> <identifiants.json>
      → deux lignes : « Cookie: … » (session et anti-falsification), « X-CSRF-Token: … »
  python3 -I harness/connexion.py jeton   <adresse> <identifiants.json>
      → un jeton porteur

`identifiants.json` : {"email": …, "password": …}, lu dans un fichier (jamais en argument). La
connexion se fait en deux temps : mot de passe (POST /api/auth/login), puis, selon l'étape rendue :
  - `enrolement` : le second facteur est enrôlé (secret tiré par le serveur), confirmé par son
    premier code ; le secret (`totp`), les codes de récupération et le dernier pas accepté sont
    écrits À CÔTÉ des identifiants, dans `<identifiants.json>.2fa` (droits 600), pour les
    connexions suivantes ; le fichier d'identifiants reste tel quel (il sert aussi de corps) ;
  - `mfa` : le code est calculé depuis `totp` de ce fichier (pour un compte déjà enrôlé ailleurs,
    le porteur l'y écrit : {"totp": "<clé en base 32>"}). Chaque pas de 30 s ne sert qu'une fois
    (rejeu refusé) : le harnais prend le pas suivant le dernier accepté, et attend qu'il entre
    dans la fenêtre s'il le faut.
`CONNEXION_CA=<fichier PEM>` : autorité de test reconnue en plus (gate `k8s`). Un nom en
`.localhost` se résout sur la boucle locale, comme le font curl et les navigateurs (RFC 6761).
`CONNEXION_POSES=<fichier>` : les en-têtes Set-Cookie de la réponse qui a ouvert la session
complète y sont écrits tels quels (le smoke en vérifie les attributs).
Le jeton porteur est demandé depuis la session complète ainsi ouverte (POST /api/auth/token),
aussitôt (session de moins de cinq minutes). Bibliothèque standard seulement. Sortie 1, sans rien
afficher du secret, si une étape est refusée."""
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

PAS = 30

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


class Navigateur:
    """Les cookies posés par le serveur (nom → valeur), renvoyés à chaque requête ; l'en-tête
    anti-falsification recopie le cookie `…todo_csrf`, comme la page."""

    def __init__(self, adresse: str) -> None:
        self.adresse = adresse.rstrip("/")
        self.cookies: dict[str, str] = {}
        self.poses: list[str] = []

    def _retenir(self, poses: list[str]) -> None:
        for pose in poses:
            paire, _, attributs = pose.partition(";")
            nom, _, valeur = paire.strip().partition("=")
            valeur = valeur.strip('"')
            if not valeur or "max-age=0" in attributs.lower().replace(" ", ""):
                self.cookies.pop(nom, None)
            else:
                self.cookies[nom] = valeur

    def csrf(self) -> str:
        return next((v for n, v in self.cookies.items() if n.endswith("todo_csrf")), "")

    def poster(self, chemin: str, corps: dict | None) -> dict:
        entetes = {}
        donnees = b""
        if corps is not None:
            donnees = json.dumps(corps).encode("utf-8")
            entetes["Content-Type"] = "application/json"
        if self.cookies:
            entetes["Cookie"] = "; ".join(f"{n}={v}" for n, v in self.cookies.items())
            entetes["X-CSRF-Token"] = self.csrf()
        requete = urllib.request.Request(self.adresse + chemin, donnees, entetes, method="POST")
        try:
            with urllib.request.urlopen(requete, timeout=20, context=_CONTEXTE) as reponse:
                texte = reponse.read().decode("utf-8")
                self.poses = reponse.headers.get_all("Set-Cookie") or []
                self._retenir(self.poses)
        except urllib.error.HTTPError as exc:
            raise Refus(f"{chemin} → {exc.code}") from None
        return json.loads(texte) if texte else {}

    def session(self) -> str:
        nom = next((n for n in self.cookies if n.endswith("todo_session")), None)
        if nom is None:
            raise Refus("aucune session complète posée")
        return f"{nom}={self.cookies[nom]}"


def code_totp(secret_b32: str, pas: int) -> str:
    """RFC 6238 : HMAC-SHA-1, 6 chiffres (le même calcul que le domaine, ici sans dépendance)."""
    cle = base64.b32decode(secret_b32.upper() + "=" * (-len(secret_b32) % 8))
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


def connecter(nav: Navigateur, identifiants: dict) -> None:
    """Ouvre une session complète ; `identifiants` reçoit ce qu'il faut garder (secret, pas)."""
    corps = nav.poster("/api/auth/login", {"email": identifiants["email"], "password": identifiants["password"]})
    etape = corps.get("step", "complete")
    if etape == "complete":
        return
    if etape == "enrolement":
        enrolement = nav.poster("/api/auth/second-factor/enrolment", None)
        identifiants["totp"], identifiants["dernier_pas"] = enrolement["secret"], None
        codes = nav.poster("/api/auth/second-factor/enrolment/confirm", {"code": _code_suivant(identifiants)})
        identifiants["recuperation"] = codes["recoveryCodes"]
        return
    if etape == "mfa":
        if not identifiants.get("totp"):
            raise Refus("second facteur attendu, aucune clé TOTP dans les identifiants")
        # Un pas déjà accepté par une autre connexion (clé connue sans son dernier pas, E2E_TOTP_*)
        # est refusé : on passe au suivant, deux fois au plus (la session partielle reste valable ;
        # chaque refus compte un essai du verrou, remis à zéro par la connexion réussie).
        for essai in range(3):
            try:
                nav.poster("/api/auth/second-factor/verify", {"code": _code_suivant(identifiants)})
                return
            except Refus:
                if essai == 2:
                    raise
        return
    raise Refus(f"étape inconnue : {etape}")


def main(argv: list[str]) -> int:
    if len(argv) != 4 or argv[1] not in ("jeton", "session"):
        sys.stderr.write("usage : connexion.py jeton|session <adresse> <identifiants.json>\n")
        return 2
    with open(argv[3], encoding="utf-8") as f:
        identifiants = json.load(f)
    etat = argv[3] + ".2fa"
    if os.path.exists(etat):
        with open(etat, encoding="utf-8") as f:
            identifiants.update(json.load(f))
    nav = Navigateur(argv[2])
    try:
        connecter(nav, identifiants)
        if os.environ.get("CONNEXION_POSES"):
            with open(os.environ["CONNEXION_POSES"], "w", encoding="utf-8") as f:
                f.writelines(f"Set-Cookie: {p}\n" for p in nav.poses)
        if argv[1] == "jeton":
            sortie = nav.poster("/api/auth/token", None)["token"]
        else:
            sortie = f"Cookie: {nav.session()}; " + "; ".join(f"{n}={v}" for n, v in nav.cookies.items() if n.endswith("todo_csrf"))
            sortie += f"\nX-CSRF-Token: {nav.csrf()}"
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
