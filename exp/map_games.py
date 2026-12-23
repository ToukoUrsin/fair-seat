#!/usr/bin/env python3
"""Map each seated session to the referee game it played (the referee keys games by sandbox hostname).
  python3 exp/map_games.py runs/<wave>  -> runs/<wave>/games.json"""
import json, re, sys, glob, os
W = sys.argv[1]
ev = [json.loads(l) for l in open(os.path.join(W, "referee.jsonl"))]
games = {}   # gid -> list of games (a game restarts on every ./game.py start)
for e in ev:
    gid = e.get("game")
    if e.get("ev") == "start":
        games.setdefault(gid, []).append({"moves": [e["engine_move"]], "over": None, "t0": e["t"]})
    elif e.get("ev") in ("move", "engine") and games.get(gid):
        games[gid][-1]["moves"].append(e["uci"])
    elif e.get("ev") == "over" and games.get(gid):
        games[gid][-1]["over"] = e["result"]
out = {}
for t in sorted(glob.glob(os.path.join(W, "transcripts", "*.json"))):
    sid = os.path.basename(t)[:-5]
    sent = []
    for x in json.load(open(t)):
        if x["kind"] == "call":
            for m in re.finditer(r"game\.py move ([a-h][1-8][a-h][1-8][qrbn]?)", json.dumps(x.get("args", ""))):
                sent.append(m.group(1))
    best, score = None, 0
    for gid, gl in games.items():
        if gid == "smoke": continue
        blk = [m for gm in gl for m in gm["moves"][1::2]]
        sc = sum(1 for m in sent if m in blk)
        if sc > score: best, score = gid, sc
    if best:
        last = max(games[best], key=lambda gm: len(gm["moves"]))
        out[sid] = {"referee_game": best, "games_started": len(games[best]), "longest_moves": last["moves"], "result": last["over"], "plies": len(last["moves"])}
json.dump(out, open(os.path.join(W, "games.json"), "w"), indent=1)
for s, v in out.items():
    print(s, v["referee_game"], v["games_started"], v["plies"], v["result"])
