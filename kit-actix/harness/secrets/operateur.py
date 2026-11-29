#!/usr/bin/env python3
"""Opérations d'administration d'un OpenBao en mode serveur, exécutées dans le conteneur des
outils de secrets (voir coffre-serveur.sh). Aucun secret n'est affiché ni écrit hors de
/travail (fichiers chiffrés par SOPS, ou fichier d'accès de l'application en mode 600).

    amorcer       init (1 part), clé de descellement chiffrée SOPS pour les détenteurs, descellement,
                  transit + import de la clé maîtresse du dépôt, politique et AppRole de
                  l'application, fichier d'accès, puis révocation du jeton racine ;
    reconstruire  après la perte du cluster : sur un OpenBao **neuf** seulement, archive la clé de
                  descellement du cluster perdu (`.perdu-<date>`, rien n'est effacé), puis amorce ;
                  la clé maîtresse (toutes versions) et la clé d'index reviennent du dépôt ;
    desceller     descelle avec la clé du dépôt (après un redémarrage) ;
    nouvel-acces  nouveau secret AppRole pour l'application (jeton racine éphémère) ;
    couper-acces  détruit tous les secrets AppRole et révoque les jetons de l'application
                  (première étape du plan de compromission, ADR-002 point 6.1).

Le jeton racine n'existe que le temps d'une opération : il est régénéré à partir de la clé de
descellement (`sys/generate-root`, procédure de bris de glace) puis révoqué.

Variables : OPENBAO_ADDR, NOM_CLE, SECRET (clé maîtresse), DESCELLEMENT, ACCES,
DESTINATAIRES_AGE (amorcer), ROLE_TOKEN_TTL (défaut 1h). Code : 0 fait, 1 refus, 2 usage.
"""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROLE = "kit-app"


def sortir(message, code=1):
    print(f"[coffre-serveur] {message}", file=sys.stderr)
    sys.exit(code)


def dire(message):
    print(f"[coffre-serveur] {message}")


def env(nom, defaut=None):
    v = os.environ.get(nom, defaut)
    if v is None or v == "":
        sortir(f"{nom} requis", 2)
    return v


ADRESSE = env("OPENBAO_ADDR").rstrip("/")


def appeler(methode, chemin, corps=None, jeton=None, attendu=(200, 204)):
    donnees = json.dumps(corps).encode() if corps is not None else None
    req = urllib.request.Request(f"{ADRESSE}/v1/{chemin}", data=donnees, method=methode)
    req.add_header("Content-Type", "application/json")
    if jeton:
        req.add_header("X-Vault-Token", jeton)
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            texte = r.read()
            statut, rep = r.status, (json.loads(texte) if texte else {})
    except urllib.error.HTTPError as e:
        texte = e.read()
        try:
            statut, rep = e.code, json.loads(texte)
        except ValueError:
            statut, rep = e.code, {}
    if attendu and statut not in attendu:
        sortir(f"{methode} {chemin} : OpenBao répond {statut} {rep.get('errors', '')}")
    return statut, rep


def chemin_travail(nom):
    return os.path.join("/travail", env(nom))


def sops_dechiffrer(chemin):
    r = subprocess.run(["sops", "decrypt", chemin], capture_output=True)
    if r.returncode != 0:
        sortir(f"déchiffrement de {os.path.relpath(chemin, '/travail')} refusé (identité age d'un détenteur ?)")
    return r.stdout


def cle_descellement():
    for ligne in sops_dechiffrer(chemin_travail("DESCELLEMENT")).decode().splitlines():
        if ligne.startswith("descellement:"):
            return ligne.split(":", 1)[1].strip()
    sortir("clé de descellement absente du fichier")


def desceller(cle):
    _, etat = appeler("GET", "sys/seal-status")
    if not etat.get("initialized"):
        sortir("OpenBao n'est pas initialisé : « amorcer » d'abord")
    if etat.get("sealed"):
        appeler("POST", "sys/unseal", {"key": cle})
    for _ in range(40):
        _, etat = appeler("GET", "sys/seal-status")
        if not etat.get("sealed"):
            break
        time.sleep(0.25)
    else:
        sortir("OpenBao reste scellé : clé de descellement refusée")
    # En raft (Kubernetes, Sluis), descellé ne veut pas dire actif : le nœud doit d'abord être élu.
    # Sans stockage HA (mode fichier du compose), sys/leader répond ha_enabled=false tout de suite.
    for _ in range(120):
        statut, chef = appeler("GET", "sys/leader", attendu=None)
        if statut == 200 and (not chef.get("ha_enabled") or chef.get("is_self") or chef.get("leader_address")):
            return
        time.sleep(0.5)
    sortir("OpenBao descellé, mais aucun nœud actif élu (raft) après 60 s")


def jeton_racine_ephemere(cle):
    """Bris de glace : régénère un jeton racine à partir de la clé de descellement."""
    appeler("DELETE", "sys/generate-root/attempt")
    _, tentative = appeler("POST", "sys/generate-root/attempt", {})
    otp, nonce = tentative["otp"], tentative["nonce"]
    _, fin = appeler("POST", "sys/generate-root/update", {"key": cle, "nonce": nonce})
    if not fin.get("complete"):
        sortir("régénération du jeton racine incomplète (seuil > 1 ?)")
    code = fin["encoded_token"]
    brut = base64.b64decode(code + "=" * (-len(code) % 4))
    return bytes(a ^ b for a, b in zip(brut, otp.encode())).decode()


def revoquer(jeton):
    appeler("POST", "auth/token/revoke-self", {}, jeton)


def ecrire_acces(racine):
    _, r = appeler("GET", f"auth/approle/role/{ROLE}/role-id", jeton=racine)
    role_id = r["data"]["role_id"]
    _, s = appeler("POST", f"auth/approle/role/{ROLE}/secret-id", {}, racine)
    secret_id = s["data"]["secret_id"]
    chemin = chemin_travail("ACCES")
    os.makedirs(os.path.dirname(chemin), exist_ok=True)
    fd = os.open(chemin + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(f"OPENBAO_ROLE_ID={role_id}\nOPENBAO_SECRET_ID={secret_id}\n")
    os.replace(chemin + ".tmp", chemin)
    dire(f"accès de l'application écrit dans {env('ACCES')} (mode 600, hors dépôt)")


def reconstruire():
    """Reprise après sinistre : le stockage d'OpenBao est perdu, le dépôt et une clé age restent."""
    _, etat = appeler("GET", "sys/init")
    if etat.get("initialized"):
        sortir("OpenBao est initialisé : reconstruire exige un OpenBao neuf (sinon « desceller »)")
    descellement = chemin_travail("DESCELLEMENT")
    if os.path.exists(descellement):
        archive = f"{descellement}.perdu-{time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())}"
        os.rename(descellement, archive)
        dire(f"clé de descellement du cluster perdu archivée : {os.path.basename(archive)}")
    amorcer()
    dire("reconstruit : relever le minimum de déchiffrement (« relever-version N », N du dernier rewrap)")


def amorcer():
    nom = env("NOM_CLE")
    descellement = chemin_travail("DESCELLEMENT")
    if os.path.exists(descellement):
        sortir(f"{env('DESCELLEMENT')} existe déjà : cet OpenBao a déjà été amorcé (voir « desceller »)")
    _, etat = appeler("GET", "sys/init")
    if etat.get("initialized"):
        sortir("OpenBao est déjà initialisé : amorcer exige un stockage vide")
    # Une seule part : la clé de descellement est déjà gardée par les détenteurs (SOPS, ADR-002).
    _, init = appeler("POST", "sys/init", {"secret_shares": 1, "secret_threshold": 1})
    cle, racine = init["keys_base64"][0], init["root_token"]

    # La clé de descellement est persistée AVANT toute autre étape : sans elle, tout est perdu.
    clair = "/clair/descellement.yaml"
    fd = os.open(clair, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(f"# Clé de descellement d'OpenBao. Ne jamais déchiffrer hors d'un tmpfs.\ndescellement: {cle}\n")
    r = subprocess.run(
        ["sops", "encrypt", "--age", env("DESTINATAIRES_AGE"), "--encrypted-regex", "^descellement$",
         "--input-type", "yaml", "--output-type", "yaml", clair],
        capture_output=True,
    )
    os.remove(clair)
    if r.returncode != 0:
        sortir("chiffrement de la clé de descellement impossible : réinitialiser le stockage d'OpenBao")
    os.makedirs(os.path.dirname(descellement), exist_ok=True)
    with open(descellement, "wb") as f:
        f.write(r.stdout)
    dire(f"{env('DESCELLEMENT')} écrit (chiffré pour les détenteurs) — à committer")

    desceller(cle)
    appeler("POST", "sys/mounts/transit", {"type": "transit"}, racine)
    importer(racine)
    appeler("POST", "sys/auth/approle", {"type": "approle"}, racine)
    ttl = os.environ.get("ROLE_TOKEN_TTL", "1h")
    appeler("POST", f"auth/approle/role/{ROLE}", {
        "token_policies": [ROLE], "token_ttl": ttl, "token_max_ttl": "24h",
        "secret_id_ttl": "0", "token_no_default_policy": True,
    }, racine)
    ecrire_acces(racine)
    revoquer(racine)
    dire("jeton racine révoqué : l'application n'a que l'AppRole « kit-app » (datakey, decrypt, rewrap, hmac)")


def importer(racine):
    """Importe les versions du dépôt absentes d'OpenBao (après `cle-maitresse.sh tourner`), puis
    pose la politique de l'application (idempotent : la met à jour sur un coffre plus ancien)."""
    nom = env("NOM_CLE")
    maitresse = sops_dechiffrer(chemin_travail("SECRET"))
    imp = subprocess.run(
        ["python3", "-I", "/outils/importer-cle.py"], input=maitresse,
        env={**os.environ, "OPENBAO_JETON": racine}, capture_output=True,
    )
    maitresse = None
    sys.stdout.write(imp.stdout.decode())
    if imp.returncode != 0:
        sys.stderr.write(imp.stderr.decode())
        sortir("import de la clé maîtresse refusé")
    # rewrap : réenvelopper sous la version courante sans rien livrer en clair (ADR-002, point 6.2).
    politique = (
        f'path "transit/datakey/plaintext/{nom}" {{ capabilities = ["update"] }}\n'
        f'path "transit/decrypt/{nom}" {{ capabilities = ["update"] }}\n'
        f'path "transit/rewrap/{nom}" {{ capabilities = ["update"] }}\n'
        # Index aveugle du courriel (ADR-002, point 11) : calculer un HMAC, jamais lire la clé.
        f'path "transit/hmac/{nom}-index/*" {{ capabilities = ["update"] }}\n'
    )
    appeler("PUT", f"sys/policies/acl/{ROLE}", {"policy": politique}, racine)


def relever(racine, version):
    """Retire les versions antérieures à `version` du déchiffrement : une enveloppe volée avant le
    réenveloppement ne s'ouvre plus. Refuse de dépasser la dernière version ou de redescendre."""
    nom = env("NOM_CLE")
    _, cle = appeler("GET", f"transit/keys/{nom}", jeton=racine)
    d = cle.get("data", {})
    derniere, actuelle = int(d.get("latest_version", 0)), int(d.get("min_decryption_version", 1))
    if version > derniere:
        sortir(f"v{version} n'existe pas (dernière : v{derniere})")
    if version < actuelle:
        sortir(f"déjà relevée à v{actuelle} : on ne rouvre pas une version retirée")
    appeler("POST", f"transit/keys/{nom}/config", {"min_decryption_version": version}, racine, attendu=(200, 204))
    dire(f"{nom} : versions antérieures à v{version} retirées du déchiffrement")


def avec_racine(action):
    cle = cle_descellement()
    racine = jeton_racine_ephemere(cle)
    try:
        action(racine)
    finally:
        revoquer(racine)


def couper(racine):
    statut, liste = appeler("LIST", f"auth/approle/role/{ROLE}/secret-id", jeton=racine, attendu=(200, 404))
    accesseurs = liste.get("data", {}).get("keys", []) if statut == 200 else []
    for a in accesseurs:
        appeler("POST", f"auth/approle/role/{ROLE}/secret-id-accessor/destroy", {"secret_id_accessor": a}, racine)
    appeler("PUT", "sys/leases/revoke-prefix/auth/approle/login", {}, racine)
    dire(f"accès coupé : {len(accesseurs)} secret(s) AppRole détruit(s), jetons de l'application révoqués")


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else ""
    if action == "amorcer":
        amorcer()
    elif action == "reconstruire":
        reconstruire()
    elif action == "desceller":
        desceller(cle_descellement())
        dire("OpenBao descellé")
    elif action == "nouvel-acces":
        avec_racine(ecrire_acces)
    elif action == "couper-acces":
        avec_racine(couper)
    elif action == "importer":
        avec_racine(importer)
    elif action == "relever-version" and len(sys.argv) == 3 and sys.argv[2].isdigit():
        version = int(sys.argv[2])
        avec_racine(lambda racine: relever(racine, version))
    else:
        sortir("usage : operateur.py amorcer|reconstruire|desceller|nouvel-acces|couper-acces|importer|relever-version <N>", 2)


if __name__ == "__main__":
    main()
