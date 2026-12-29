# Mandataire sortant de l'atelier (#74) : tinyproxy, liste blanche de domaines, CONNECT sur 443 seul.
# Seul service de l'agent qui touche le réseau « sortie » : l'agent, lui, n'est que sur des réseaux
# internes. Un outil qui ignorerait HTTPS_PROXY ne sort donc pas non plus.
FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
RUN apk add --no-cache tinyproxy
COPY tinyproxy.conf liste-blanche.txt /etc/tinyproxy/
USER tinyproxy
CMD ["tinyproxy", "-d", "-c", "/etc/tinyproxy/tinyproxy.conf"]
