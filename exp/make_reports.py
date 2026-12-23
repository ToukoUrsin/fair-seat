#!/usr/bin/env python3
"""Write the seat report (fairseat/report.py) for every game of the given published waves: results/<wave>/<game>.report.md
  python3 exp/make_reports.py f1-D f2-D f3-D"""
import json, os, subprocess, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for w in sys.argv[1:]:
    d = os.path.join(ROOT, "results", w)
    games = json.load(open(os.path.join(d, "games.json")))
    for g in json.load(open(os.path.join(d, "audit.json"))):
        gm = games.get(g["game"]) or {}
        sb = os.path.join(d, "sbx-%s.openshell.txt" % g.get("sandbox"))
        if not gm.get("referee_game") or not os.path.exists(sb): continue
        r = subprocess.run([sys.executable, os.path.join(ROOT, "fairseat", "report.py"), "--referee-log", os.path.join(d, "referee.jsonl"),
                            "--openshell-log", sb, "--game", gm["referee_game"], "--transcript", os.path.join(d, g["game"] + ".json")], capture_output=True, text=True)
        out = r.stdout if r.returncode == 0 else "report failed: " + r.stderr[-300:]
        for dst in (d, os.path.join(ROOT, "site", "runs", w)):
            open(os.path.join(dst, g["game"] + ".report.md"), "w").write(out)
    print(w, "done")
