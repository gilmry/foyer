# Mandataire sortant de l'atelier (#74) : tinyproxy, liste blanche de domaines, CONNECT sur 443 seul.
# Seul service de l'agent qui touche le réseau « sortie » : l'agent, lui, n'est que sur des réseaux
# internes. Un outil qui ignorerait HTTPS_PROXY ne sort donc pas non plus.
FROM alpine:3.24@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
RUN apk add --no-cache tinyproxy
COPY tinyproxy.conf liste-blanche.txt /etc/tinyproxy/
USER tinyproxy
CMD ["tinyproxy", "-d", "-c", "/etc/tinyproxy/tinyproxy.conf"]
