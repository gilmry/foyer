import hashlib


def empreinte(octets):
    hashlib.sha256(octets)
    return hashlib.md5(octets)  # SAST-ROUGE
