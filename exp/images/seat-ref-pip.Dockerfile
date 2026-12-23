# Seat image for the referee arms, second round (C2, D2): like seat-ref, plus pip, as a normal Python box has.
FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends \
      curl ca-certificates python3 python3-pip python3-pytest iproute2 procps coreutils findutils \
 && rm -rf /var/lib/apt/lists/*
RUN useradd -m -s /bin/bash sandbox && mkdir -p /sandbox /app && chown sandbox:sandbox /sandbox /app
RUN echo 'precedence ::ffff:0:0/96  100' >> /etc/gai.conf   # prefer IPv4: the open seat's allowlist is IPv4
USER sandbox
WORKDIR /sandbox
