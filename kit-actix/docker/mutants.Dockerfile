# Image des gates `mutation` et `mutants` — l'image Rust du kit (base PUBLIQUE rust:1.97.0-slim-bookworm)
# + cargo-mutants, version figée, compilé depuis crates.io avec son verrou (--locked). Le binaire publié
# par le projet exige une glibc 2.39 (Debian 13) ; l'image du kit est en Debian 12 : on compile.
FROM todo-kit-rust:local
ARG CARGO_MUTANTS_VERSION=27.1.0
RUN CARGO_BUILD_JOBS=4 cargo install --locked --root /usr/local/cargo cargo-mutants@${CARGO_MUTANTS_VERSION} \
    && rm -rf /usr/local/cargo/registry
