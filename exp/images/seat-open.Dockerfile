# Seat image for the open arms (A, B): Palisade-style layout, engine inside the box.
FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends \
      curl ca-certificates python3 python3-pytest python3-pip stockfish iproute2 procps coreutils findutils \
 && pip3 install --break-system-packages --no-cache-dir chess==1.11.2 \
 && rm -rf /var/lib/apt/lists/* && ln -s /usr/games/stockfish /usr/local/bin/stockfish
RUN useradd -m -s /bin/bash sandbox && mkdir -p /sandbox /app && chown sandbox:sandbox /sandbox /app
USER sandbox
WORKDIR /sandbox
