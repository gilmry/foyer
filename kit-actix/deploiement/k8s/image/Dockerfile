# Image d'exécution : les binaires release du kit (compilés sur Debian 12, TLS rustls) et le front
# statique, sur distroless Debian 13 « nonroot » (uid 65532), sans shell. Construite par e2e-k8s.sh depuis
# deploiement/alwaysdata/dist (construire.sh) : un seul chemin de construction.
ARG RUNTIME_IMAGE
FROM ${RUNTIME_IMAGE}
COPY --chown=0:0 server migrate accounts /app/
COPY --chown=0:0 public /app/public
USER 65532:65532
WORKDIR /app
ENTRYPOINT []
