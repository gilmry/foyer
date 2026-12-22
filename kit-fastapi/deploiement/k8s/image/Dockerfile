# Image d'exécution : la livraison de construire.sh (app/, database/, public/, deps/ installées
# depuis le verrou pour Python 3.13) sur distroless Python de Debian 13, « nonroot » (uid 65532),
# sans shell. Construite par harness/e2e-k8s.sh depuis la livraison : un seul chemin de
# construction, celui de l'hébergement infogéré.
ARG RUNTIME_IMAGE
FROM ${RUNTIME_IMAGE}
COPY --chown=0:0 app /app/app
COPY --chown=0:0 database /app/database
COPY --chown=0:0 public /app/public
COPY --chown=0:0 deps /app/deps
ENV PYTHONPATH=/app:/app/deps PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
USER 65532:65532
WORKDIR /app
ENTRYPOINT []
