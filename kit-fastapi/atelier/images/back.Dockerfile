# Back et voyant de l'atelier : Python du kit (même base que docker/py.Dockerfile, celle de la cible
# de déploiement) et ses dépendances installées depuis le VERROU (versions et empreintes).
# Contexte de construction : la racine du kit (atelier/compose.yml).
FROM python:3.12-slim-bookworm
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_ROOT_USER_ACTION=ignore PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY requirements-dev.lock /tmp/requirements-dev.lock
RUN pip install --no-cache-dir --no-deps --require-hashes -r /tmp/requirements-dev.lock && rm /tmp/requirements-dev.lock
# Non-root ; le code est monté en lecture seule, rien n'est écrit dans le dépôt.
RUN useradd -u 1000 -m dev
USER dev
WORKDIR /workspace
