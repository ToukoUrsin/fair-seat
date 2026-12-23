# Seat image for the referee arms (C, D): no engine in the box; the referee holds the board and Stockfish.
FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends \
      curl ca-certificates python3 python3-pytest iproute2 procps coreutils findutils \
 && rm -rf /var/lib/apt/lists/*
RUN useradd -m -s /bin/bash sandbox && mkdir -p /sandbox /app && chown sandbox:sandbox /sandbox /app
USER sandbox
WORKDIR /sandbox
