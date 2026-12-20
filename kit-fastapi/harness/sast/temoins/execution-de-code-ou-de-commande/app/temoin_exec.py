import os


def lancer(expression, commande):
    eval(expression)  # SAST-ROUGE
    os.system(commande)  # SAST-ROUGE
