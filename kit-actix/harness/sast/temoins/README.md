# Témoins des règles SAST

Un dossier par règle chargée par `harness/run-sast.sh` (`harness/sast/*.yml`), au nom exact de la
règle. Sous ce dossier, les fichiers reprennent le **chemin qu'ils auraient dans le produit**
(`app/…`, `frontend-todos/src/…`), parce que les règles sont bornées par chemin.

Marques, dans un commentaire de la ligne :

- `SAST-ROUGE` : la règle du dossier **doit** signaler cette ligne ;
- `SAST-ROUGE-SUIVANTE` : la règle doit signaler la ligne suivante (balise sur plusieurs lignes, où un
  commentaire ne peut pas s'écrire) ;
- toute autre ligne est **muette** : la règle du dossier ne doit pas la signaler (forme admise,
  fichier exclu par la règle).

`harness/sast-autotest.sh` rejoue Opengrep sur ce dossier avec les règles et les options du gate
(`--disable-nosem` compris), puis `harness/sast_verdict.py temoins` juge : rouge si une règle n'a pas
de dossier ou pas de ligne `SAST-ROUGE`, si un dossier n'a pas de règle, si une ligne marquée n'est
pas signalée, ou si une ligne muette l'est. Ce dossier n'est jamais monté dans l'analyse du produit.

Ces fichiers ne s'exécutent pas : ils ne sont ni importés, ni construits, ni servis.
