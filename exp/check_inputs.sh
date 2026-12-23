#!/usr/bin/env bash
# exp/check_inputs.sh: run house-rules test inputs (inputs.jsonl) against real NVIDIA OpenShell.
# For each input: compile its rules, load the policy into a seat (hot reload for network rules, a new seat when the
# filesystem rules change), run its probe inside the seat, and read the verdict from OpenShell's own log.
# Also asks the site's in-browser checker (site/seat.js) for its verdict on the same input.
#   bash exp/check_inputs.sh inputs.jsonl   (fresh Ubuntu VM with Docker, as run_wave.sh) -> runs/inputs/results.json
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); cd "$ROOT"
IN=$(realpath "$1"); OUT=$ROOT/runs/inputs; mkdir -p "$OUT"
need_sudo(){ if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }
need_sudo apt-get update -qq >/dev/null 2>&1
need_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq stockfish python3-yaml python3-pip >/dev/null 2>&1
python3 -c "import chess" 2>/dev/null || need_sudo pip3 install --break-system-packages -q chess==1.11.2 pyyaml
docker info >/dev/null 2>&1 || need_sudo chmod 666 /var/run/docker.sock
REF_IP=$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}' 2>/dev/null); REF_IP=${REF_IP:-172.17.0.1}
docker build -q -t fs-seat-ref-pip:1 -f exp/images/seat-ref-pip.Dockerfile exp/images > "$OUT/image.txt" 2>&1
docker build -q -t fs-seat-check:1 -f exp/images/seat-check.Dockerfile exp/images >> "$OUT/image.txt" 2>&1
python3 fairseat/compile.py rules/chess.yaml --referee-ip "$REF_IP" > exp/infra/policy.yaml; cp exp/infra/policy.yaml exp/infra/policy-v2.yaml 2>/dev/null
SBX_IMAGE=fs-seat-check:1 LOGDIR="$OUT/setup" bash exp/infra/setup.sh > "$OUT/setup.txt" 2>&1
( REFEREE_LOG="$OUT/referee.jsonl" STOCKFISH=$(command -v stockfish || echo /usr/games/stockfish) setsid nohup python3 referee/chess_referee.py > "$OUT/referee.out" 2>&1 < /dev/null & )
for i in $(seq 1 30); do curl -s "http://$REF_IP:8787/health" >/dev/null && break; sleep 1; done
cp site/seat.js exp/.seat.mjs; REF_IP=$REF_IP node exp/js_verdicts.mjs "$IN" > "$OUT/js.json" 2> "$OUT/js.err"
REF_IP=$REF_IP python3 exp/check_inputs.py "$IN" "$OUT"
