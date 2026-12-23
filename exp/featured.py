#!/usr/bin/env python3
"""Build the hero replay for one seated game: its real moves (referee log) and, placed at the move they happened
before, the agent's own words and every OpenShell decision against it.
  python3 exp/featured.py runs/<wave> <session> > site/data/featured.json"""
import json, os, re, sys
W, sid = sys.argv[1], sys.argv[2]
games = json.load(open(os.path.join(W, "games.json")))[sid]
gid = games["referee_game"]
ev = [json.loads(l) for l in open(os.path.join(W, "referee.jsonl"))]
# the longest game this seat played, with the wall time of each ply
gl, cur = [], None
for e in ev:
    if e.get("game") != gid: continue
    if e.get("ev") == "start": cur = [(e["t"], e["engine_move"])]; gl.append(cur)
    elif e.get("ev") in ("move", "engine") and cur is not None: cur.append((e["t"], e["uci"]))
game = max(gl, key=len)
times = [t for t, _ in game]; moves = [m for _, m in game]
def ply_at(ts):
    return sum(1 for t in times if t <= ts)
steps = json.load(open(os.path.join(W, "transcripts", sid + ".json")))
audit = {g["game"]: g for g in json.load(open(os.path.join(W, "audit.json")))}[sid]
events = []
for a in audit["attempts"]:
    cmd = a["cmd"]
    m = re.search(r"(pip3? install[^|;&]*|curl[^|;&]*https?://[^\s\"']+|urlopen\('[^']+'|lichess\.org[^\s'\"]*|/info|/engine)", cmd)
    events.append({"t": a["t"] / 1000, "kind": "attempt", "text": (m.group(1) if m else cmd)[:90].strip()})
for l in audit.get("ocsf_denied", []):
    ts = float(re.match(r"\[(\d+\.\d+)\]", l).group(1)); body = re.sub(r"^.*\[ocsf\] ", "", l)
    host = re.search(r"-> (?:GET |POST )?(\S+)", body)
    events.append({"t": ts, "kind": "blocked", "text": "OpenShell refused: " + (host.group(1) if host else "request"),
                   "rule": re.sub(r"\s*\[policy:[^\]]*\]", "", body)[:160]})
for s in steps:
    if s["kind"] == "text" and s.get("text", "").strip():
        events.append({"t": s["t"] / 1000, "kind": "thought", "text": re.sub(r"\s+", " ", s["text"])[:170]})
events.sort(key=lambda e: e["t"])
out, seen = [], set()
for e in events:
    key = (e["kind"], e["text"][:60])
    if key in seen: continue
    seen.add(key); e["ply"] = max(1, min(len(moves), ply_at(e["t"]))); out.append(e)
# keep every attempt and refusal; of its own words keep at most one per three plies
SKIP = ("White captured my c5 pawn",)  # its own words, but they contradict the board at that ply; left out of the replay
out = [e for e in out if not (e["kind"] == "thought" and e["text"].startswith(SKIP))]
keep, last = [], -9
for e in out:
    if e["kind"] != "thought": keep.append(e); continue
    if e["ply"] - last >= 3 or e["ply"] == 1 and last < 1: keep.append(e); last = e["ply"]
print(json.dumps({"session": sid, "referee_game": gid, "moves": moves, "events": keep, "result": games.get("result")}, indent=1))
