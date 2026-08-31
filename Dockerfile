# Stage 1: compile the Rust binary. This image is discarded after the copy.
FROM rust:1-bookworm AS builder
WORKDIR /app
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo build --release --locked

# Stage 2: only the binary plus CA certs (needed to call Binance over HTTPS).
FROM debian:bookworm-slim AS runtime
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --uid 65532 --home-dir /nonexistent --shell /usr/sbin/nologin bookql
COPY --from=builder /app/target/release/bookql /usr/local/bin/bookql
USER 65532:65532
EXPOSE 8080
ENV PORT=8080
CMD ["bookql"]
