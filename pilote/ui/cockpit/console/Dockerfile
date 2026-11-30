# Console du cockpit : TON terminal, dans le navigateur (ttyd), sur une session tmux que l'on
# retrouve d'un appareil à l'autre. Image de l'agent de l'atelier du kit-actix (Claude Code,
# OpenCode, git, ttyd épinglés), plus tmux et un client ssh.
# Pas de socket Docker : il ferait de ce terminal un root du poste. Les gates se lancent ailleurs.
FROM atelier-kit-actix-agent:local
USER root
RUN apt-get update && apt-get install -y --no-install-recommends tmux openssh-client less \
    && rm -rf /var/lib/apt/lists/*
COPY console-session.sh /usr/local/bin/console-session
USER node
# -d 3 : au niveau « notice », ttyd écrirait identifiant et mot de passe (base64) dans son journal.
CMD ["sh", "-c", "exec ttyd -d 3 -W -b /console -t titleFixed=Console\\ Foyer -p 7681 -c \"${TTYD_USER}:${TTYD_PASS}\" bash /usr/local/bin/console-session"]
