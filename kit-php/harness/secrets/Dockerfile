# Outils de secrets du kit : age (Debian 12), sops (publication officielle, somme vérifiée),
# python3-cryptography (import de la clé maîtresse dans OpenBao, BYOK) et curl.
# Rien de ceci ne s'installe sur le poste : les gates passent par cette image.
FROM debian:bookworm-slim
ARG SOPS_VERSION=v3.13.3
ARG SOPS_SHA256=e5bec3346a873ae91d871550f3e698c1aad962aff462a080e40f25fde17fef6b
RUN apt-get update \
 && apt-get install -y --no-install-recommends age python3-cryptography curl ca-certificates jq \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSLo /usr/local/bin/sops "https://github.com/getsops/sops/releases/download/${SOPS_VERSION}/sops-${SOPS_VERSION}.linux.amd64" \
 && echo "${SOPS_SHA256}  /usr/local/bin/sops" | sha256sum -c - \
 && chmod 755 /usr/local/bin/sops
# Aucun secret dans l'image ; l'utilisateur sans privilège travaille dans /travail (monté).
RUN useradd -m -u 1000 secrets
USER secrets
WORKDIR /travail
