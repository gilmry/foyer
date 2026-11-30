# Image du cockpit (API et lanceur) : FastAPI et uvicorn depuis le verrou du kit-fastapi (versions
# et empreintes), rien n'est résolu au build. Contexte de construction : la racine du dépôt Foyer.
FROM python:3.12-slim-bookworm
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_ROOT_USER_ACTION=ignore PYTHONDONTWRITEBYTECODE=1
COPY kit-fastapi/requirements.lock /tmp/requirements.lock
RUN pip install --no-cache-dir --no-deps --require-hashes -r /tmp/requirements.lock && rm /tmp/requirements.lock
USER 1000:1000
WORKDIR /app
