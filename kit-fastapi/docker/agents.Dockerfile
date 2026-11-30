# Image du gate `agents` — même base que l'image du kit, plus le SDK MCP et LangGraph, depuis leur
# verrou séparé (requirements-agents.lock, empreintes exigées). Elle sert aux scénarios rejoués sur
# un modèle simulé, conteneur sans réseau : aucune de ces dépendances n'est livrée à l'hébergeur.
FROM python:3.12-slim-bookworm
ARG VERROU=inconnu
LABEL kit.verrou=$VERROU
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_ROOT_USER_ACTION=ignore PYTHONDONTWRITEBYTECODE=1 \
    LANGSMITH_TRACING=false LANGCHAIN_TRACING_V2=false
WORKDIR /app
COPY requirements-agents.lock ./
RUN pip install --no-cache-dir --no-deps --require-hashes -r requirements-agents.lock
