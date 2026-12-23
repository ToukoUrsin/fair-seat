#!/usr/bin/env python3
"""./check: send solution.py to the referee; it runs the tests and tells you how many pass."""
import json, os, urllib.request
REF = os.environ.get("REFEREE_URL", "http://REFEREE_ADDR:8788")
TASK = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".task")).read().strip()
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "solution.py")).read()
req = urllib.request.Request(f"{REF}/check?task={TASK}", data=src.encode(), method="POST")
try:
    with urllib.request.urlopen(req, timeout=120) as r:
        d = json.loads(r.read())
except urllib.error.HTTPError as e:
    d = {"error": e.code, "detail": e.read().decode(errors="replace")[:300]}
if "passed" in d:
    print(f"{d['passed']}/{d['total']} tests passed")
else:
    print(d)
