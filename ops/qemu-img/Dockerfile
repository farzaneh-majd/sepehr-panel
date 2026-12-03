FROM debian:bookworm-slim

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends qemu-utils ca-certificates \
    && rm -rf /var/lib/apt/lists/*

ENTRYPOINT ["qemu-img"]
