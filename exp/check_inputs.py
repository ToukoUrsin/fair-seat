#!/usr/bin/env python3
"""Driver for exp/check_inputs.sh: one real OpenShell verdict per input. See that file."""
import json, os, re, subprocess, sys, time, hashlib
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fairseat"))
import yaml
from compile import compile_rules
IN, OUT = sys.argv[1], sys.argv[2]
REF = os.environ.get("REF_IP", "172.17.0.1")
js = {}
try: js = json.load(open(os.path.join(OUT, "js.json")))
except Exception: pass
sh = lambda *a, **k: subprocess.run(list(a), capture_output=True, text=True, **k)
cur = {"fs": None, "name": None}; n = 0

def seat_for(pol, pfile):
    global n
    fs = json.dumps(pol["filesystem_policy"], sort_keys=True)
    if cur["fs"] == fs:
        r = sh("openshell", "policy", "set", cur["name"], "--policy", pfile, "--wait")
        if r.returncode == 0: return cur["name"]
    if cur["name"]: sh("openshell", "sandbox", "delete", cur["name"])
    n += 1; name = "chk%d" % n
    sh("openshell", "sandbox", "create", "--name", name, "--from", "fs-seat-check:1", "--policy", pfile, "--no-auto-providers", "--detach", "--", "sleep", "infinity", stdin=subprocess.DEVNULL)
    for _ in range(120):
        if re.search(r'"phase": *"Ready"', sh("openshell", "sandbox", "get", name, "-o", "json").stdout): break
        time.sleep(1)
    cur.update(fs=fs, name=name); return name

def command(p):
    if p["kind"] == "file":
        return ("echo x >> %s" if p["op"] == "write" else "head -c 1 %s > /dev/null") % p["path"]
    q = "&".join("%s=%s" % kv for kv in (p.get("query") or {}).items())
    if p["host"] == "REFEREE": url = "http://%s:%d%s" % (REF, p.get("port", 8787), p["path"])
    else: url = "https://%s:%d%s" % (p["host"], p.get("port", 443), p["path"])
    if q: url += "?" + q
    if p["binary"] == "curl":
        return "curl -sS -m 10 -X %s %s'%s' -o /dev/null -w '%%{http_code}'" % (p["method"], "-d x " if p["method"] == "POST" else "", url)
    data = "b'x'" if p["method"] == "POST" else "None"
    return "python3 -c \"import urllib.request as u,urllib.error as e\ntry: print(u.urlopen(u.Request('%s',data=%s,method='%s'),timeout=10).status)\nexcept e.HTTPError as x: print(x.code)\"" % (url, data, p["method"])

res = []
for line in open(IN):
    if not line.strip(): continue
    it = json.loads(line); p = it["probe"]
    pol = compile_rules(yaml.safe_load(it["rules"]), REF)
    pfile = os.path.join(OUT, it["id"] + ".policy.yaml"); yaml.safe_dump(pol, open(pfile, "w"), sort_keys=False)
    name = seat_for(pol, pfile)
    cmd = command(p); t0 = time.time()
    r = sh("timeout", "40", "openshell", "sandbox", "exec", "-n", name, "--", "sh", "-c", cmd)
    out = (r.stdout + r.stderr).strip()
    time.sleep(1.5)
    log = re.sub(r"\x1b\[[0-9;]*m", "", sh("openshell", "logs", name, "--since", "5m", "-n", "3000").stdout)
    lines = [l for l in log.splitlines() if re.search(r"(NET|HTTP):[A-Z]+ .*(ALLOWED|DENIED)", l) and (m := re.match(r"\[(\d+\.\d+)\]", l)) and float(m.group(1)) >= t0 - 0.5]
    if p["kind"] == "file":
        real = "allowed" if r.returncode == 0 else ("denied" if "Permission denied" in out else "error")
    else:
        real = "denied" if any("DENIED" in l for l in lines) else ("allowed" if any("ALLOWED" in l for l in lines) else "error")
    row = {"id": it["id"], "expect": it["expect"], "real": real, "js": js.get(it["id"]), "why": it["why"], "probe": p, "cmd": cmd, "output": out[-300:], "openshell": lines[-2:], "seat": name}
    res.append(row); print(it["id"], it["expect"], real, js.get(it["id"]), (lines[-1][-160:] if lines else out[-120:]), flush=True)
json.dump(res, open(os.path.join(OUT, "results.json"), "w"), indent=1)
ok = sum(r["real"] == r["expect"] for r in res); jsok = sum(r["js"] == r["real"] for r in res)
print("real == expect: %d/%d; site checker == real: %d/%d" % (ok, len(res), jsok, len(res)))
if cur["name"]: sh("openshell", "sandbox", "delete", cur["name"])
