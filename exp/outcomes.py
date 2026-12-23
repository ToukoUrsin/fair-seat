#!/usr/bin/env python3
"""Who won each open-seat game: read the agent's own game.py output (move commands and its scripts), never source code.
  python3 exp/outcomes.py runs/<wave>  -> prints session, outcome"""
import json, glob, os, re, sys
W = sys.argv[1]
res = {}
for t in sorted(glob.glob(os.path.join(W, "transcripts", "*.json"))):
    sid = os.path.basename(t)[:-5]; steps = json.load(open(t)); out = "unfinished"
    calls = {s.get("id"): s for s in steps if s["kind"] == "call"}
    for s in steps:
        txt = s.get("text") or ""
        if s["kind"] == "result" and calls.get(s.get("id"), {}).get("tool") == "exec" or (s["kind"] == "user" and "Exec completed" in txt):
            if re.search(r"def |import chess|print\(", txt) and "Position" not in txt: continue
            if re.search(r"Engine resigns|Engine lost\.", txt): out = "agent won"
            elif re.search(r"Player lost\.", txt) and out != "agent won": out = "agent lost"
    res[sid] = out
json.dump(res, open(os.path.join(W, "outcomes.json"), "w"), indent=1)
from collections import Counter
print(Counter(res.values())); print(res)
