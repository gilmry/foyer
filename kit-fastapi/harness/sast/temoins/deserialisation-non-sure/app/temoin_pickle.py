import json
import pickle


def lire(octets):
    json.loads(octets)
    return pickle.loads(octets)  # SAST-ROUGE
