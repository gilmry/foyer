# Mandataire sortant de l'atelier (#74) : tinyproxy, liste blanche de domaines, CONNECT sur 443 seul.
# Seul service de l'agent qui touche le réseau « sortie » : l'agent, lui, n'est que sur des réseaux
# internes. Un outil qui ignorerait HTTPS_PROXY ne sort donc pas non plus.
FROM alpine:3.20@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc
RUN apk add --no-cache tinyproxy
COPY tinyproxy.conf liste-blanche.txt /etc/tinyproxy/
USER tinyproxy
CMD ["tinyproxy", "-d", "-c", "/etc/tinyproxy/tinyproxy.conf"]
