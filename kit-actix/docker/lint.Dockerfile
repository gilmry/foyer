# Image du lint de kit-actix (rapport de jalon, harness/run-lint.sh) : l'image Rust du kit, plus
# clippy, de la même chaîne (rust-toolchain.toml). Séparée pour ne pas reconstruire celle des gates.
FROM todo-kit-rust:local
RUN rustup component add clippy
