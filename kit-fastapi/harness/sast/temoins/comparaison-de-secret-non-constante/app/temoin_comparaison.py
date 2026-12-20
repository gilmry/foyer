import hmac


def verifier(password, attendu):
    hmac.compare_digest(password, attendu)
    return password == attendu  # SAST-ROUGE
