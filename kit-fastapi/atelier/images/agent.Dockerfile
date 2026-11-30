# Agent de l'atelier : un harnais de code (Claude Code par défaut, OpenCode au choix) dans un
# terminal web (ttyd), sur le Python du kit et ses dépendances verrouillées : les hooks y jouent
# les gates verify et architecture sans Docker (harness/structure.sh). Repris de l'atelier de
# kit-actix, versions épinglées. Contexte de construction : la racine du kit.
FROM node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb AS node

FROM python:3.12-slim-bookworm
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_ROOT_USER_ACTION=ignore PYTHONDONTWRITEBYTECODE=1
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git ripgrep \
    && rm -rf /var/lib/apt/lists/*
# Node et npm de l'image épinglée ci-dessus (le harnais de code est un paquet npm).
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
 && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx
# ttyd publié par le projet (le paquet Debian n'a pas toujours -W), empreinte vérifiée.
ARG TTYD_VERSION=1.7.7
ARG TTYD_SHA256=8a217c968aba172e0dbf3f34447218dc015bc4d5e59bf51db2f2cd12b7be4f55
RUN curl -fsSL -o /usr/local/bin/ttyd \
      "https://github.com/tsl0922/ttyd/releases/download/${TTYD_VERSION}/ttyd.x86_64" \
 && echo "${TTYD_SHA256}  /usr/local/bin/ttyd" | sha256sum -c - && chmod 755 /usr/local/bin/ttyd
COPY requirements-dev.lock /tmp/requirements-dev.lock
RUN pip install --no-cache-dir --no-deps --require-hashes -r /tmp/requirements-dev.lock && rm /tmp/requirements-dev.lock
RUN npm install -g @anthropic-ai/claude-code@2.1.332 opencode-ai@1.19.6 && npm cache clean --force
COPY atelier/images/agent-lancer.sh /usr/local/bin/agent-lancer
# Utilisateur non root ; aucun volume pour ~/.claude : le jeton vient de l'environnement.
RUN useradd -u 1000 -m dev
USER dev
WORKDIR /workspace
# -d 3 : erreurs et avertissements seulement. Au niveau « notice », ttyd écrit l'identifiant et le
# mot de passe du terminal (en base64) dans son journal, que la vue « journaux » de l'atelier montre.
CMD ["sh", "-c", "exec ttyd -d 3 -W -b /terminal -p 7681 -c \"${TTYD_USER}:${TTYD_PASS}\" agent-lancer"]
