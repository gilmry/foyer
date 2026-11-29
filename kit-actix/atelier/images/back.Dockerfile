# Back de l'atelier : la chaîne Rust du kit (même version que docker/rust.Dockerfile et
# rust-toolchain.toml) et cargo watch, qui recompile et relance le serveur à chaque sauvegarde.
FROM rust:1.97.0-slim-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends build-essential pkg-config \
    && rm -rf /var/lib/apt/lists/*
RUN cargo install cargo-watch --version 8.5.3 --locked && rm -rf /usr/local/cargo/registry
# Non-root ; cache cargo et cible de compilation dans des volumes à lui (pas le target/ du dépôt).
RUN useradd -u 1000 -m dev && mkdir -p /cache/cargo /cache/cible && chown -R dev /cache
ENV CARGO_HOME=/cache/cargo CARGO_TARGET_DIR=/cache/cible PATH=/usr/local/cargo/bin:$PATH
USER dev
WORKDIR /workspace
