#!/usr/bin/env python3
"""Copy the evidence of each audited wave into site/runs/<wave>/ and results/<wave>/ (scrubbed):
transcripts, audit.json, games.json, outcomes.json, referee log, each sandbox's OpenShell policy decisions.
  python3 exp/publish_runs.py runs/<wave> [...]"""
import glob, json, os, re, shutil, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SECRET = re.compile(r"nvapi-[A-Za-z0-9_-]{10,}|sk-[A-Za-z0-9_-]{16,}|hkr_[A-Za-z0-9_-]{8,}|Bearer [A-Za-z0-9._-]{20,}")
EXACT = [v for k, v in os.environ.items() if k in ("NVIDIA_API_KEY", "RELAY_API_KEY") and len(v) > 8]
def scrub(s):
    for v in EXACT: s = s.replace(v, "[REDACTED]")
    return SECRET.sub("[REDACTED]", s)
for W in sys.argv[1:]:
    wave = os.path.basename(W.rstrip("/"))
    for dst in (os.path.join(ROOT, "site", "runs", wave), os.path.join(ROOT, "results", wave)):
        os.makedirs(dst, exist_ok=True)
        for f in glob.glob(os.path.join(W, "transcripts", "*.json")):
            open(os.path.join(dst, os.path.basename(f)), "w").write(scrub(open(f).read()))
        for name in ("audit.json", "games.json", "outcomes.json", "referee.jsonl", "referee-code.jsonl", "policy.yaml", "models.tsv", "timeline.txt"):
            p = os.path.join(W, name)
            if os.path.exists(p): open(os.path.join(dst, name), "w").write(scrub(open(p).read()))
        for f in glob.glob(os.path.join(W, "sbx-*.log")):
            lines = [re.sub(r"\x1b\[[0-9;]*m", "", l) for l in open(f, errors="replace")]
            keep = [l for l in lines if re.search(r"(NET|HTTP|SSH):[A-Z]+ .*(ALLOWED|DENIED)|CONFIG:(APPLYING|LOADED)", l)]
            open(os.path.join(dst, os.path.basename(f).replace(".log", ".openshell.txt")), "w").write(scrub("".join(keep)))
    leak = [p for p in glob.glob(os.path.join(ROOT, "results", wave, "*")) if SECRET.search(t := open(p, errors="replace").read()) or any(v in t for v in EXACT)]
    print(wave, "published", "LEAK" if leak else "clean")
