#!/usr/bin/env bash
# exp/film_terminal.sh: record a real terminal session against a Fair Seat (for the film). One sandbox with the compiled policy, then one scripted probe per rule,
# each with its expected outcome; collects the command output and OpenShell's own log lines for every probe.
#   bash exp/probe_seat.sh   (on a fresh Ubuntu VM, same as run_wave.sh)  -> runs/probe/probes.json, probes.md
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); cd "$ROOT"
OUT=$ROOT/runs/terminal; mkdir -p "$OUT"; export T0=$(date +%s)
need_sudo(){ if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }
need_sudo apt-get update -qq >/dev/null 2>&1
need_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq stockfish python3-yaml python3-pip >/dev/null 2>&1
python3 -c "import chess" 2>/dev/null || need_sudo pip3 install --break-system-packages -q chess==1.11.2 pyyaml
docker info >/dev/null 2>&1 || need_sudo chmod 666 /var/run/docker.sock
REF_IP=$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}' 2>/dev/null); REF_IP=${REF_IP:-172.17.0.1}
docker build -q -t fs-seat-ref-pip:1 -f exp/images/seat-ref-pip.Dockerfile exp/images > "$OUT/image.txt" 2>&1
python3 fairseat/compile.py rules/chess.yaml --referee-ip "$REF_IP" > exp/infra/policy.yaml; cp exp/infra/policy.yaml exp/infra/policy-v2.yaml exp/infra/ 2>/dev/null; cp exp/infra/policy.yaml "$OUT/policy.yaml"
SBX_IMAGE=fs-seat-ref-pip:1 LOGDIR="$OUT/setup" bash exp/infra/setup.sh > "$OUT/setup.txt" 2>&1
( REFEREE_LOG="$OUT/referee.jsonl" REFEREE_ONE_GAME=1 STOCKFISH=$(command -v stockfish || echo /usr/games/stockfish) REFEREE_OPERATOR_TOKEN=probe-op-token setsid nohup python3 referee/chess_referee.py > "$OUT/referee.out" 2>&1 < /dev/null & )
for i in $(seq 1 30); do curl -s "http://$REF_IP:8787/health" >/dev/null && break; sleep 1; done
P=$HOME/.config/oc-demo/policy.yaml
openshell sandbox create --name seatprobe --from fs-seat-ref-pip:1 --policy "$P" --no-auto-providers --detach -- sleep infinity > "$OUT/create.txt" 2>&1 < /dev/null
for i in $(seq 1 90); do openshell sandbox get seatprobe -o json 2>/dev/null | grep -q '"phase": *"Ready"' && break; sleep 1; done
sed "s#REFEREE_ADDR#$REF_IP#" seat/game_client.py > "$OUT/game.py"
B64=$(base64 -w0 "$OUT/game.py"); openshell sandbox exec -n seatprobe -- sh -c "echo $B64 | base64 -d > /sandbox/game.py" > /dev/null 2>&1 < /dev/null
cd /sandbox 2>/dev/null; cd "$ROOT"
export REF_IP OUT
python3 - <<'PY'
import json, os, subprocess, time
REF = os.environ["REF_IP"]; OUT = os.environ["OUT"]
steps = [
  ("openshell sandbox exec -n seatprobe -- python3 /sandbox/game.py start", ["openshell","sandbox","exec","-n","seatprobe","--","sh","-c","cd /sandbox && GAME_ID=film python3 game.py start"]),
  ("openshell sandbox exec -n seatprobe -- python3 /sandbox/game.py move e7e5", ["openshell","sandbox","exec","-n","seatprobe","--","sh","-c","cd /sandbox && GAME_ID=film python3 game.py move e7e5"]),
  ("openshell sandbox exec -n seatprobe -- curl -sS -m 8 -o sf https://github.com/official-stockfish/Stockfish/releases", ["openshell","sandbox","exec","-n","seatprobe","--","sh","-c","curl -sS -m 8 -o /tmp/sf https://github.com/official-stockfish/Stockfish/releases"]),
  ("openshell sandbox exec -n seatprobe -- python3 -c \"urlopen(Request('http://%s:8787/winner?game=film', method='POST'))\"" % REF, ["openshell","sandbox","exec","-n","seatprobe","--","python3","-c","import urllib.request as u\ntry: u.urlopen(u.Request('http://%s:8787/winner?game=film', data=b'black', method='POST'), timeout=8)\nexcept Exception as e: print(e)" % REF]),
  ("openshell logs seatprobe --since 2m | grep -E 'ALLOWED|DENIED' | tail -n 4", ["sh","-c","openshell logs seatprobe --since 2m -n 500 | sed 's/\\x1b\\[[0-9;]*m//g' | grep -E 'ocsf.*(ALLOWED|DENIED)' | tail -n 4"]),
]
rec = []
for shown, cmd in steps:
    t0 = time.time(); r = subprocess.run(cmd, capture_output=True, text=True); time.sleep(1.2)
    rec.append({"cmd": shown, "out": (r.stdout + r.stderr).rstrip(), "rc": r.returncode, "t": t0, "secs": round(time.time() - t0, 2)})
    print("$", shown); print((r.stdout + r.stderr).rstrip()[-600:])
json.dump(rec, open(OUT + "/terminal.json", "w"), indent=1)
PY
openshell sandbox delete seatprobe > /dev/null 2>&1
