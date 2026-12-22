def appeler(client, adresse):
    client.get(adresse)
    return client.get(adresse, verify=False)  # SAST-ROUGE
