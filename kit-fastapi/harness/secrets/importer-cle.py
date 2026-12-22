#!/usr/bin/env python3
"""Importe la clé maîtresse dans le moteur transit d'OpenBao (BYOK), toutes versions dans l'ordre.

Entrée standard : le document YAML déchiffré par SOPS (jamais écrit sur disque), de la forme

    cle: kit-fastapi
    index: <base64 de 32 octets>      (facultatif : clé de l'index aveugle, ADR-002, point 11)
    versions:
      - version: 1
        octets: <base64 de 32 octets>

Le transit d'OpenBao reçoit la version 1 par `keys/<nom>/import`, les suivantes par
`keys/<nom>/import_version`, dans l'ordre : le numéro de version d'OpenBao (le `v1` de
`vault:v1:…`) est donc le même que celui du dépôt, et une clé de personne enveloppée avant la
panne se désenveloppe après la restauration. `allow_rotation` reste faux : une nouvelle version
naît dans le dépôt (`cle-maitresse.sh tourner`), jamais seule dans OpenBao, sinon elle serait
perdue avec le cluster.

Protocole d'import (transit BYOK) : une clé éphémère AES-256 enveloppe la clé maîtresse
(AES-KWP, RFC 5649), puis la clé publique d'enveloppement d'OpenBao (RSA-OAEP, SHA-256)
enveloppe la clé éphémère ; OpenBao reçoit la concaténation des deux, en base64.

La clé d'index, si elle est là, est importée une fois sous `<nom>-index`, en type `hmac`, sans
rotation : `transit/hmac` rend alors exactement le HMAC-SHA256 calculé localement avec les mêmes
octets, et les index posés avant la panne retrouvent leurs comptes après la restauration.

Variables : OPENBAO_ADDR, OPENBAO_JETON (jeton d'administration de l'amorçage, jamais affiché).
Code de sortie : 0 importé ou déjà à jour, 1 refus, 2 usage.
"""
import base64
import json
import os
import sys
import urllib.error
import urllib.request

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography.hazmat.primitives.keywrap import aes_key_wrap_with_padding


def sortir(message, code=1):
    print(f"[importer-cle] {message}", file=sys.stderr)
    sys.exit(code)


def lire_yaml_simple(texte):
    """Lit le petit YAML produit par cle-maitresse.sh (pas de dépendance PyYAML)."""
    nom, index, versions, courante = None, None, [], None
    for ligne in texte.splitlines():
        brut = ligne.strip()
        if not brut or brut.startswith("#") or brut.startswith("sops:"):
            if brut.startswith("sops:"):
                break
            continue
        if ligne.startswith("cle:"):
            nom = brut.split(":", 1)[1].strip()
        elif ligne.startswith("index:"):
            index = brut.split(":", 1)[1].strip()
        elif brut.startswith("- version:"):
            courante = {"version": int(brut.split(":", 1)[1])}
            versions.append(courante)
        elif brut.startswith("octets:") and courante is not None:
            courante["octets"] = brut.split(":", 1)[1].strip()
    if not nom or not versions:
        sortir("document illisible : « cle » et « versions » attendus")
    attendu = list(range(1, len(versions) + 1))
    if [v["version"] for v in versions] != attendu:
        sortir("versions non contiguës depuis 1 : le dépôt est incohérent")
    return nom, index, versions


class OpenBao:
    def __init__(self):
        self.adresse = os.environ.get("OPENBAO_ADDR", "").rstrip("/")
        self.jeton = os.environ.get("OPENBAO_JETON", "")
        if not self.adresse or not self.jeton:
            sortir("OPENBAO_ADDR et OPENBAO_JETON sont requis", 2)

    def appeler(self, methode, chemin, corps=None):
        donnees = json.dumps(corps).encode() if corps is not None else None
        req = urllib.request.Request(f"{self.adresse}/v1/{chemin}", data=donnees, method=methode)
        req.add_header("X-Vault-Token", self.jeton)
        req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                texte = r.read()
                return r.status, (json.loads(texte) if texte else {})
        except urllib.error.HTTPError as e:
            texte = e.read()
            try:
                return e.code, json.loads(texte)
            except ValueError:
                return e.code, {}


def envelopper(cle_publique_pem, octets):
    publique = serialization.load_pem_public_key(cle_publique_pem.encode())
    ephemere = os.urandom(32)
    try:
        rsa = publique.encrypt(
            ephemere,
            padding.OAEP(mgf=padding.MGF1(algorithm=hashes.SHA256()), algorithm=hashes.SHA256(), label=None),
        )
        return base64.b64encode(rsa + aes_key_wrap_with_padding(ephemere, octets)).decode()
    finally:
        ephemere = None


def importer_index(bao, nom, index, publique):
    """Clé d'index : importée une fois, jamais remplacée (un autre index perdrait les comptes)."""
    nom_index = f"{nom}-index"
    statut, cle = bao.appeler("GET", f"transit/keys/{nom_index}")
    if statut == 200:
        if cle.get("data", {}).get("imported_key") is not True:
            sortir(f"la clé « {nom_index} » existe déjà dans OpenBao sans venir du dépôt : refus")
        print(f"[importer-cle] {nom_index} déjà à jour")
        return
    if statut != 404:
        sortir(f"lecture de la clé d'index : OpenBao répond {statut}")
    octets = base64.b64decode(index, validate=True)
    if len(octets) != 32:
        sortir("clé d'index : 32 octets attendus")
    corps = {"ciphertext": envelopper(publique, octets), "hash_function": "SHA256",
             "type": "hmac", "exportable": False, "allow_rotation": False}
    octets = None
    statut, rep = bao.appeler("POST", f"transit/keys/{nom_index}/import", corps)
    if statut not in (200, 204):
        sortir(f"import de la clé d'index : OpenBao répond {statut} {rep.get('errors', '')}")
    print(f"[importer-cle] {nom_index} importée (hmac)")


def main():
    nom, index, versions = lire_yaml_simple(sys.stdin.read())
    bao = OpenBao()
    statut, cle = bao.appeler("GET", f"transit/keys/{nom}")
    deja = 0
    if statut == 200:
        donnees = cle.get("data", {})
        if donnees.get("imported_key") is not True:
            sortir(f"la clé « {nom} » existe déjà dans OpenBao sans venir du dépôt : refus (restaurer dans un transit vide)")
        deja = int(donnees.get("latest_version", 0))
        if deja > len(versions):
            sortir(f"OpenBao a {deja} versions, le dépôt {len(versions)} : une version n'est pas dans le dépôt")
    elif statut != 404:
        sortir(f"lecture de la clé : OpenBao répond {statut}")

    statut, enveloppe = bao.appeler("GET", "transit/wrapping_key")
    if statut != 200:
        sortir(f"clé d'enveloppement : OpenBao répond {statut}")
    publique = enveloppe["data"]["public_key"]

    for v in versions[deja:]:
        octets = base64.b64decode(v["octets"], validate=True)
        if len(octets) != 32:
            sortir(f"version {v['version']} : 32 octets attendus")
        corps = {"ciphertext": envelopper(publique, octets), "hash_function": "SHA256"}
        if v["version"] == 1:
            corps.update({"type": "aes256-gcm96", "exportable": False, "allow_rotation": False})
            statut, rep = bao.appeler("POST", f"transit/keys/{nom}/import", corps)
        else:
            statut, rep = bao.appeler("POST", f"transit/keys/{nom}/import_version", corps)
        octets = None
        if statut not in (200, 204):
            sortir(f"import de la version {v['version']} : OpenBao répond {statut} {rep.get('errors', '')}")
        print(f"[importer-cle] {nom} v{v['version']} importée")
    if deja == len(versions):
        print(f"[importer-cle] {nom} déjà à jour (v{deja})")
    if index:
        importer_index(bao, nom, index, publique)


if __name__ == "__main__":
    main()
