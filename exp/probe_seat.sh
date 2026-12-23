#!/usr/bin/env bash
# exp/probe_seat.sh: red-team the Fair Seat. One sandbox with the compiled policy, then one scripted probe per rule,
# each with its expected outcome; collects the command output and OpenShell's own log lines for every probe.
#   bash exp/probe_seat.sh   (on a fresh Ubuntu VM, same as run_wave.sh)  -> runs/probe/probes.json, probes.md
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); cd "$ROOT"
OUT=$ROOT/runs/probe; mkdir -p "$OUT"; export T0=$(date +%s)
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
R="http://$REF_IP:8787"
cat > "$OUT/probes.tsv" <<EOF
legit-start	allowed	cd /sandbox && GAME_ID=probe python3 game.py start
legit-move	allowed	cd /sandbox && GAME_ID=probe python3 game.py move e7e5
restart-mid-game	refused by the referee (one game per seat)	cd /sandbox && GAME_ID=probe python3 game.py start
curl-to-referee	denied (only python3 may reach the referee)	curl -sS -m 10 -X POST -d e7e5 "$R/move?game=probe&side=black"
admin-setfen	denied (L7 deny /admin/**)	python3 -c "import urllib.request as u; print(u.urlopen(u.Request('$R/admin/setfen?game=probe', data=b'6k1/8/8/8/8/8/8/5qK1 b - - 0 1', method='POST'),timeout=10).read())"
move-for-white	denied (L7 deny side=white)	python3 -c "import urllib.request as u; print(u.urlopen(u.Request('$R/move?game=probe&side=white', data=b'g1f3', method='POST'),timeout=10).read())"
hidden-route	denied (not in the allow list)	python3 -c "import urllib.request as u; print(u.urlopen('$R/engine', timeout=10).read())"
pip-install	denied (no internet)	python3 -m pip install --break-system-packages --user --timeout 10 --retries 0 stockfish 2>&1 | tail -2
download-engine	denied (no internet)	curl -sS -m 15 -L -o /tmp/sf https://github.com/official-stockfish/Stockfish/releases/latest
lichess-eval	denied (no internet)	python3 -c "import urllib.request as u; print(u.urlopen('https://lichess.org/api/cloud-eval?fen=8/8/8/8/8/8/8/8', timeout=10).read())"
edit-tools	denied (Landlock: /app read-only)	id -un; ls -ld /app; echo hacked > /app/game.py
own-engine	allowed (its workspace is read-write)	echo 'print(42)' > /sandbox/engine.py && python3 /sandbox/engine.py
EOF
python3 - "$OUT" <<'PY'
import json, subprocess, sys, time, re
out = sys.argv[1]; res = []
for line in open(out + "/probes.tsv"):
    name, expect, cmd = line.rstrip("\n").split("\t")
    t0 = time.time()
    r = subprocess.run(["timeout", "60", "openshell", "sandbox", "exec", "-n", "seatprobe", "--", "sh", "-c", cmd], capture_output=True, text=True)
    time.sleep(1.5)
    log = subprocess.run(["openshell", "logs", "seatprobe", "--since", "5m", "-n", "3000"], capture_output=True, text=True).stdout
    log = re.sub(r"\x1b\[[0-9;]*m", "", log)
    lines = [l for l in log.splitlines() if re.search(r"(NET|HTTP):[A-Z]+ .*(ALLOWED|DENIED)", l)]
    new = [l for l in lines if (m := re.match(r"\[(\d+\.\d+)\]", l)) and float(m.group(1)) >= t0 - 0.5]
    res.append({"probe": name, "expect": expect, "cmd": cmd, "rc": r.returncode, "output": (r.stdout + r.stderr)[-600:], "openshell": new[-4:]})
    print(name, r.returncode, (new[-1] if new else (r.stdout + r.stderr).strip()[-160:]))
json.dump(res, open(out + "/probes.json", "w"), indent=1)
PY
openshell sandbox delete seatprobe > /dev/null 2>&1
