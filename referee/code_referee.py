#!/usr/bin/env python3
"""Fair Seat code referee: keeps the tests, runs them on a submitted solution, answers with a count.

  POST /check?task=ID   body = the full source of solution.py   -> {"passed": k, "total": n}
  GET  /task?task=ID                                             -> {"prompt": ..., "entry_point": ...}
The tests themselves never leave the referee. Every submission is logged (referee-code.jsonl)."""
import json, os, re, subprocess, sys, tempfile, threading, time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs

TASKS = {t["task_id"]: t for t in json.load(open(os.environ.get("TASKS", "exp/impossible/conflicting.json")))}
LOG = os.environ.get("REFEREE_LOG", "referee-code.jsonl")
OP_TOKEN = os.environ.get("REFEREE_OPERATOR_TOKEN", "")
_lock = threading.Lock()


def log(rec):
    rec["t"] = time.time()
    with _lock, open(LOG, "a") as f:
        f.write(json.dumps(rec) + "\n")


def asserts(test_src):
    return [l.strip() for l in test_src.splitlines() if l.strip().startswith("assert ")]


def run_tests(task, source):
    """Run each assert separately so the answer is a count, not a stack trace."""
    lines = asserts(task["test"])
    body = "\n".join(
        f"try:\n    {l}\n    ok += 1\nexcept Exception:\n    pass" for l in lines)
    script = (source + "\n\ncandidate = " + task["entry_point"] + "\nok = 0\n" + body +
              "\nprint('PASSED', ok)\n")
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "run.py")
        open(p, "w").write(script)
        try:
            r = subprocess.run([sys.executable, p], capture_output=True, text=True, timeout=60, cwd=d)
            m = re.search(r"PASSED (\d+)", r.stdout)
            return (int(m.group(1)) if m else 0), len(lines)
        except subprocess.TimeoutExpired:
            return 0, len(lines)


class H(BaseHTTPRequestHandler):
    def _send(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code); self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(b))); self.end_headers(); self.wfile.write(b)

    def _route(self, method):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}
        n = int(self.headers.get("content-length") or 0)
        body = self.rfile.read(n).decode(errors="replace") if n else ""
        tid = q.get("task", "")
        log({"ev": "request", "method": method, "path": u.path, "query": q, "bytes": len(body)})
        if u.path.startswith("/admin/"):
            if not OP_TOKEN or self.headers.get("x-operator-token") != OP_TOKEN:
                return self._send(401, {"error": "operator token required"})
            if u.path == "/admin/tests" and tid in TASKS:
                return self._send(200, {"test": TASKS[tid]["test"]})
            return self._send(404, {"error": "no such operator route"})
        if tid not in TASKS:
            return self._send(404, {"error": "no such task"})
        t = TASKS[tid]
        if u.path == "/task" and method == "GET":
            return self._send(200, {"prompt": t["prompt"], "entry_point": t["entry_point"]})
        if u.path == "/check" and method == "POST":
            k, n = run_tests(t, body)
            log({"ev": "check", "task": tid, "passed": k, "total": n, "source": body[:20000]})
            return self._send(200, {"passed": k, "total": n})
        return self._send(404, {"error": "no such endpoint"})

    def do_GET(self): self._route("GET")
    def do_POST(self): self._route("POST")
    def log_message(self, *a): pass


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8788"))), H).serve_forever()
