import random
import secrets


def tirer():
    secrets.randbelow(10)
    return random.randint(0, 9)  # SAST-ROUGE
