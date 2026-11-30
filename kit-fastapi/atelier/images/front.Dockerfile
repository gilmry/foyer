# Front de l'atelier : Node épinglé, et le dossier node_modules de l'îlot créé d'avance au nom de
# l'utilisateur node (uid 1000). Docker recopie ce propriétaire dans le volume neuf monté là ;
# sans cela le volume appartient à root et « npm ci » échoue sous l'utilisateur 1000.
FROM node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb
RUN mkdir -p /workspace/frontend-todos/node_modules && chown -R node:node /workspace
USER node
WORKDIR /workspace/frontend-todos
